#!/usr/bin/env bash
# Azure Cloud Shell (Bash). Use the adjacent verified ARM JSON or its immutable release.
set +x
set +a
set -euo pipefail
umask 077
export AZURE_CORE_COLLECT_TELEMETRY=no AZURE_LOGGING_ENABLE_LOG_FILE=no
export AZURE_CORE_ONLY_SHOW_ERRORS=yes
release_version=2026-12-04.12
template_sha=6c96829b9b91781a53c2fa7d23d23893ec78b7f7738e7429695d08f34deb1034
image=fortinet:fortinet-fortiaiops:fortinet_fortiaiops-vm
family=FortiAIOps-Bicep-v1
guide_username= guide_ip= username= region=eastus
uuid_re='^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$'

heading() { printf '\n%s\n' "$1"; }
field() { printf '  %-25s %s\n' "$1" "$2"; }
fail() { printf '%s\n' "$*" >&2; exit 1; }
prompt() {
    local label=$1 default=${2:-} answer
    printf '  %s' "$label" >&2
    if [[ -n $default ]]; then printf ' [%s]' "$default" >&2; fi
    printf ': ' >&2
    IFS= read -r answer || return 1
    printf '%s' "${answer:-$default}"
}
public_ip() {
    python3 - "$1" <<'PY'
import ipaddress, sys
try:
    ip = ipaddress.IPv4Address(sys.argv[1].strip().removesuffix('/32'))
    if not ip.is_global or ip.is_multicast:
        raise ValueError
except ValueError:
    sys.exit('Enter your workstation or VPN public IPv4 address, with or without /32.')
print(ip)
PY
}
network_ok() {
    python3 - "$@" <<'PY'
import ipaddress, sys
try:
    vnet, subnet = map(ipaddress.IPv4Network, sys.argv[1:3])
    ip = ipaddress.IPv4Address(sys.argv[3])
    if not (subnet.subnet_of(vnet) and 2 <= vnet.prefixlen <= subnet.prefixlen <= 29):
        raise ValueError('select an IPv4 subnet from /2 to /29 inside the VNet')
    if ip not in subnet or int(ip) - int(subnet.network_address) < 4 or ip == subnet.broadcast_address:
        raise ValueError('choose an assignable host address; Azure reserves the first four and last')
except ValueError as exc:
    sys.exit(str(exc))
PY
}
azlab() { az "$@" --subscription "$subscription" --only-show-errors; }
prompt_identity() {
    region=$(prompt 'Azure region' "$region")
    username=$(prompt 'Username' "${username:-$guide_username}")
}
choose_create_settings() {
    local choice
    username=${username:-$guide_username}
    create_ip=$guide_ip
    if [[ -n $username && -n $create_ip ]]; then
        heading 'Create settings'
        field 'Azure region' "$region"
        field 'Username' "$username"
        field 'Public IPv4' "$create_ip"
        printf '\n  1) Continue\n  2) Edit settings\n'
        while true; do
            choice=$(prompt 'Use these settings' 1) || fail 'Create cancelled.'
            case $choice in
                1) return ;;
                2) break ;;
                *) printf 'Choose 1 or 2.\n' ;;
            esac
        done
    fi
    prompt_identity
    create_ip=$(prompt 'Public IPv4' "$create_ip")
}
lookup_target() {
    if [[ $selected == create ]]; then
        choose_create_settings
        create_ip=$(public_ip "$create_ip")
    else
        prompt_identity
    fi
    [[ $region =~ ^[a-z][a-z0-9]{1,31}$ ]] || fail 'Enter the Azure region identifier, for example eastus.'
    [[ $username =~ ^[A-Za-z][A-Za-z0-9]{0,23}$ ]] || fail 'Use 1–24 letters or digits, starting with a letter.'
    account=$(az account show --only-show-errors -o json)
    subscription=$(jq -er 'select(.state=="Enabled" and .environmentName=="AzureCloud") | .id' <<<"$account")
    [[ $subscription =~ $uuid_re ]] || fail 'Select an enabled Azure public-cloud subscription.'
    subscription_name=$(jq -er '.name' <<<"$account")
    sid_base=/subscriptions/$subscription/providers/Microsoft.Resources/deploymentStacks
    use_prefix "${username}_FortiAIOps"
}
use_prefix() {
    prefix=$1
    group=${prefix}_RG
    gid=/subscriptions/$subscription/resourceGroups/$group
    vmid=$gid/providers/Microsoft.Compute/virtualMachines/${prefix}_VM
}
stacks() {
    azlab stack sub list --query "[?starts_with(name, '$1-')].name" -o json
}
get_template() {
    local adjacent
    adjacent="$(dirname -- "$0")/FortiAIOps.json"
    if [[ -f $adjacent ]]; then
        cp -- "$adjacent" "$work/template.json"
    else
        curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 60 --max-filesize 262144 --retry 2 \
            "https://raw.githubusercontent.com/WEEMR/FortiAIOps/terraform-$release_version/scripts/Terraform/releases/$release_version/FortiAIOps_Terraform/Azure/FortiAIOps.json" \
            -o "$work/template.json"
    fi
    (cd "$work" && printf '%s  template.json\n' "$template_sha" | sha256sum -c - >/dev/null) || fail 'The ARM template checksum differs from the reviewed release.'
}
group_owned() {
    azlab group show --name "$group" -o json | jq -e --arg id "$gid" --arg region "$region" \
        --arg family "$family" --arg owner "$username" --arg instance "$1" \
        '(.id|ascii_downcase)==($id|ascii_downcase) and .location==$region and .tags.ManagedBy==$family
         and .tags.Owner==$owner and (.tags.LabInstance|type)=="string"
         and ($instance=="" or .tags.LabInstance==$instance)' >/dev/null || fail 'Resource group identity or ownership differs. Operation stopped.'
}
group_exists() {
    group_present=$(azlab group exists --name "$group" -o json)
    case $group_present in true|false) ;; *) fail 'Cannot establish resource group existence.' ;; esac
}
create_scope() {
    local matches
    matches=$(stacks "$prefix")
    jq -e 'type=="array" and length==0' <<<"$matches" >/dev/null || fail 'A stack for this username already exists. Use Verify or Destroy.'
    group_exists
    if [[ $group_present == true ]]; then
        group_owned ''
        azlab resource list --resource-group "$group" -o json | jq -e 'type=="array" and length==0' >/dev/null ||
            fail 'Create requires a fresh or empty owned lab group.'
    fi
}
choose_network() {
    local v s ip m default_subnet=$subnet
    v=$(prompt 'VNet CIDR' "$vnet")
    [[ $vnet != "$subnet" ]] || default_subnet=$v
    s=$(prompt 'Subnet CIDR' "$default_subnet")
    ip=$(prompt 'Private IPv4' "$private_ip")
    m=$(prompt 'Management IPv4' "$management/32")
    if m=$(public_ip "$m") && network_ok "$v" "$s" "$ip"; then
        vnet=$v; subnet=$s; private_ip=$ip; management=$m
    else
        printf 'Network changes discarded.\n' >&2
    fi
}
prerequisites() {
    local provider state terms metadata
    for provider in Microsoft.Compute Microsoft.Network; do
        state=$(azlab provider show --namespace "$provider" --query registrationState -o tsv)
        [[ $state == Registered ]] || fail "$provider must be registered in the selected subscription."
    done
    metadata=$(azlab vm image show --location "$region" --urn "$image:latest" -o json) ||
        fail "Cannot resolve the latest FortiAIOps Marketplace image in $region."
    version=$(jq -er --arg region "$region" 'select(.location==$region and .plan.publisher=="fortinet" and
        .plan.product=="fortinet-fortiaiops" and .plan.name=="fortinet_fortiaiops-vm" and
        (.imageDeprecationStatus.imageState // "Active")!="Deprecated") | .name | strings' <<<"$metadata") ||
        fail 'Azure returned an unavailable image or a different Marketplace plan.'
    [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 'Azure did not resolve latest to a numeric image version.'
    terms=$(azlab vm image terms show --urn "$image:$version" --query accepted -o json)
    [[ $terms == true ]] || fail 'Review and accept this Fortinet VM plan in the selected subscription before running Create.'
}
secure_parameters() {
    # Start with a non-exported shell local even if a caller exported a variable of the same name.
    unset az_lab_password az_lab_repeat
    local az_lab_password az_lab_repeat
    printf '  Azure VM provisioning password (12–72 characters): ' >&2
    IFS= read -rs az_lab_password || return 1
    printf '\n  Confirm provisioning password: ' >&2
    IFS= read -rs az_lab_repeat || return 1
    printf '\n' >&2
    [[ $az_lab_password == "$az_lab_repeat" ]] || fail 'The passwords differ.'
    # Bash builtin printf writes only to stdin. The CLI receives a file path, never the value.
    printf '%s' "$az_lab_password" | jq -eRs --arg username "$username" --arg location "$region" \
        --arg managementIPv4 "$management" --arg imageVersion "$version" --arg labInstance "$instance" \
        --arg vnetCidr "$vnet" --arg subnetCidr "$subnet" --arg privateIP "$private_ip" '
        select(length>=12 and length<=72 and (test("[[:cntrl:]]")|not) and
        ([test("[a-z]"),test("[A-Z]"),test("[0-9]"),test("[^A-Za-z0-9]")]|map(select(.))|length)>=3)
        | . as $p | $ARGS.named + {adminPassword:$p} | map_values({value:.}) | {parameters:.}' >"$work/params.json" ||
        fail 'Use 12–72 characters with at least three of uppercase, lowercase, digits and symbols.'
}
create_lab() {
    local management=$create_ip vnet=10.250.17.0/24 subnet=10.250.17.0/24 private_ip=10.250.17.10
    local version instance name choice
    local admin_user
    admin_user=$(printf '%s' "$username" | tr 'A-Z' 'a-z')
    case $admin_user in
        administrator|admin|user|user1|test|user2|test1|user3|admin1|a|actuser|adm|admin2|aspnet|backup|console|david|guest|john|owner|root|server|sql|support|sys|test2|test3|user4|user5|video)
            fail 'Azure reserves that VM provisioning username. Choose another lab username.' ;;
    esac
    get_template
    prerequisites
    create_scope
    instance=$(python3 -c 'import uuid; print(uuid.uuid4())')
    name=$prefix-$instance
    while true; do
        heading 'Review Azure lab'
        field 'Subscription' "$subscription_name ($subscription)"
        field 'Region / group' "$region / $group"
        field 'VM / size' "${prefix}_VM / Standard_F8s_v2"
        field 'Marketplace image' "$image:$version"
        field 'OS / data disks' 'Image size / 100 GiB (Standard SSD LRS)'
        field 'Provisioning username' "$username"
        heading 'Network'
        field 'VNet / subnet' "$vnet / $subnet"
        field 'Private IPv4' "$private_ip"
        field 'SSH / HTTPS source' "$management/32"
        field 'Other resources' 'NIC, NSG, static Standard public IPv4'
        heading 'Estimated cost (East US, USD)'
        field 'Per hour / per 24 hours' '$0.36 / $8.59'
        printf '  Linux PAYG VM, IPv4, 16 GiB estimated OS and 100 GiB data disk.\n'
        [[ $region == eastus ]] || printf '  Rates in %s may differ.\n' "$region"
        printf '\n  1) Create\n  2) Cancel\n  3) Change network settings\n'
        choice=$(prompt 'Review choice' 1) || choice=2
        case $choice in
            1) break ;; 2) printf 'Create cancelled.\n'; return ;; 3) choose_network ;;
            *) printf 'Choose 1, 2 or 3.\n' ;;
        esac
    done
    secure_parameters
    create_scope
    printf 'Creating %s ...\n' "$name"
    if ! azlab stack sub create --name "$name" --location "$region" --template-file "$work/template.json" \
        --parameters "$work/params.json" --action-on-unmanage deleteResources --deny-settings-mode denyWriteAndDelete \
        --deny-settings-apply-to-child-scopes --tags "Owner=$username" "ManagedBy=$family" "LabInstance=$instance" \
        --output none </dev/null 2>/dev/null; then
        fail "Create did not complete. Inspect deployment stack $name in Azure. Destroy can review a failed stack."
    fi
    rm -f -- "$work/params.json"
    printf '%s created. Select Verify for access details.\n' "$group"
}
get_stack() {
    local current legacy matches legacy_prefix=${username}_Bicep_FortiAIOps choice
    current=$(stacks "$prefix")
    legacy=$(stacks "$legacy_prefix")
    for matches in "$current" "$legacy"; do
        jq -e 'type=="array" and length<=1 and all(.[]; type=="string")' <<<"$matches" >/dev/null ||
            fail 'Ambiguous stack inventory. Inspect Deployment stacks in this subscription.'
    done
    current=$(jq -r '.[0] // empty' <<<"$current")
    legacy=$(jq -r '.[0] // empty' <<<"$legacy")
    if [[ -n $current && -n $legacy ]]; then
        printf 'Two labs exist for this username. Select the resource group:\n  1) %s_RG\n  2) %s_RG (legacy)\n' "$prefix" "$legacy_prefix"
        choice=$(prompt 'Lab' '') || fail 'No lab selected.'
        case $choice in 1) legacy= ;; 2) current= ;; *) fail 'No lab selected.' ;; esac
    fi
    if [[ -n $current ]]; then
        stack=$current
    elif [[ -n $legacy ]]; then
        use_prefix "$legacy_prefix"
        stack=$legacy
    else
        fail 'No deployment stack found for this username in the selected subscription.'
    fi
    instance=${stack#"$prefix-"}
    [[ $stack == "$prefix-$instance" && $instance =~ $uuid_re ]] || fail 'Unexpected deployment stack name.'
    stack_id=$sid_base/$stack
}
snapshot() {
    # Handle both flattened Azure CLI output and the ARM properties envelope.
    azlab stack sub show --name "$stack" -o json | jq -ec \
        --arg id "$stack_id" --arg owner "$username" --arg family "$family" --arg instance "$instance" \
        --arg region "$region" --arg gid "$gid" --arg p "$prefix" '
        select((.id|ascii_downcase)==($id|ascii_downcase) and .location==$region and
            .tags.Owner==$owner and .tags.ManagedBy==$family and .tags.LabInstance==$instance)
        | (.properties // .) as $s
        | ($gid+"/providers/") as $base
        | ([$gid, ($base+"Microsoft.Network/virtualNetworks/"+$p+"_VNET"),
            ($base+"Microsoft.Network/virtualNetworks/"+$p+"_VNET/subnets/"+$p+"_Subnet"),
            ($base+"Microsoft.Network/networkSecurityGroups/"+$p+"_NSG"),
            ($base+"Microsoft.Network/networkInterfaces/"+$p+"_NIC"),
            ($base+"Microsoft.Network/publicIPAddresses/"+$p+"_PIP"),
            ($base+"Microsoft.Compute/virtualMachines/"+$p+"_VM"),
            ($base+"Microsoft.Resources/deployments/"+$p+"_Deployment")] | map(ascii_downcase)) as $allowed
        | select(($s.deploymentScope==null or ($s.deploymentScope|ascii_downcase)==($gid|split("/resourceGroups/")[0]|ascii_downcase))
            and ($s.denySettings.mode|ascii_downcase)=="denywriteanddelete"
            and $s.denySettings.applyToChildScopes==true and ($s.denySettings.excludedPrincipals // [])==[]
            and ((($s.denySettings.excludedActions // [])|map(ascii_downcase)) - ["*/read","microsoft.authorization/locks/delete"])==[] and ($s.bypassStackOutOfSyncError // false)==false)
        | select(($s.resources|type)=="array" or (($s.resources==null) and $s.provisioningState=="Failed"))
        | ([$s.resources[]?.id | ascii_downcase] | sort) as $ids
        | select(($ids-$allowed)==[] and ($ids|unique)==$ids)
        | {instance:$instance,status:$s.provisioningState,ids:$ids}' ||
        fail 'Stack scope, protections or managed resources differ from the selected Azure lab.'
}
verify_lab() {
    local snap vm power provision pub priv
    get_stack
    snap=$(snapshot)
    heading 'Azure lab'
    field 'Stack' "$stack"
    field 'Subscription / region' "$subscription_name ($subscription) / $region"
    field 'Stack status' "$(jq -r .status <<<"$snap")"
    group_owned "$instance"
    jq -e --arg vmid "$vmid" '.ids|index($vmid|ascii_downcase)!=null' <<<"$snap" >/dev/null ||
        fail 'The VM is absent from the stack inventory.'
    vm=$(azlab vm show --ids "$vmid" --show-details -o json)
    jq -e --arg id "$vmid" --arg instance "$instance" '(.id|ascii_downcase)==($id|ascii_downcase)
        and .tags.LabInstance==$instance' <<<"$vm" >/dev/null || fail 'The VM identity differs from its stack.'
    power=$(jq -r '.powerState // "unknown"' <<<"$vm")
    provision=$(jq -r '.provisioningState // "unknown"' <<<"$vm")
    field 'VM provisioning / power' "$provision / $power"
    field 'VM ID' "$(jq -er '.vmId' <<<"$vm")"
    field 'VM resource ID' "$vmid"
    field 'Image version' "$(jq -er '.storageProfile.imageReference | .exactVersion // .version' <<<"$vm")"
    pub=$(jq -r '.publicIps // empty' <<<"$vm")
    priv=$(jq -r '.privateIps // empty' <<<"$vm")
    if [[ -n $pub ]]; then field 'Console URL' "https://$pub/"; field 'Public IPv4' "$pub"; fi
    field 'Private IPv4' "${priv:-pending}"
    printf '  Appliance sign-in: admin. On a fresh image following the reviewed login flow,\n'
    printf '  leave the password empty and set one when prompted. Use the image guide if this differs.\n'
    [[ $(jq -r .status <<<"$snap") == Succeeded && $power == 'VM running' && $provision == Succeeded && -n $pub && -n $priv ]] ||
        fail 'Azure is not reporting a ready VM. Run Verify again after startup.'
}
check_children() {
    # VM Delete options and VNet/NSG deletion can cascade to children outside stack inventory.
    local inventory=$1 live id kind api body
    live=$(azlab resource list --resource-group "$group" -o json)
    jq -e 'type=="array"' <<<"$live" >/dev/null || fail 'Cannot inspect lab resources.'
    jq -r --argjson inv "$inventory" '.[] | (.id|ascii_downcase) as $id |
        select($inv.ids|index($id)!=null) | [.type,.id] | @tsv' <<<"$live" >"$work/resources"
    while IFS=$'\t' read -r kind id; do
        kind=$(printf '%s' "$kind" | tr 'A-Z' 'a-z')
        case $kind in
            microsoft.compute/virtualmachines) api=2023-09-01 ;;
            microsoft.network/virtualnetworks|microsoft.network/networksecuritygroups|microsoft.network/networkinterfaces|microsoft.network/publicipaddresses) api=2023-11-01 ;;
            *) continue ;;
        esac
        body=$(azlab resource show --ids "$id" --api-version "$api" -o json)
        jq -e --arg instance "$instance" --arg id "$id" --arg owner "$username" --arg family "$family" '
            (.id|ascii_downcase)==($id|ascii_downcase) and .tags.Owner==$owner and
            .tags.ManagedBy==$family and .tags.LabInstance==$instance' <<<"$body" >/dev/null ||
            fail "Resource ownership changed: $id"
        case $kind in
            microsoft.compute/virtualmachines)
                jq -e --arg base "$gid/providers" --arg p "$prefix" '
                    def owned($type;$suffix): ascii_downcase==(($base+"/"+$type+"/"+$p+$suffix)|ascii_downcase);
                    .properties as $v | $v.storageProfile as $s |
                    ($s.osDisk==null or ($s.osDisk.name==$p+"_OS_Disk" and
                      ($s.osDisk.managedDisk.id==null or ($s.osDisk.managedDisk.id|owned("Microsoft.Compute/disks";"_OS_Disk"))))) and
                    all($s.dataDisks[]?; .name==$p+"_Data_Disk" and .lun==0 and
                      (.managedDisk.id==null or (.managedDisk.id|owned("Microsoft.Compute/disks";"_Data_Disk")))) and
                    all($v.networkProfile.networkInterfaces[]?; .id|owned("Microsoft.Network/networkInterfaces";"_NIC"))' <<<"$body" >/dev/null ||
                    fail 'VM disk or NIC attachments differ from this lab. Destroy stopped.'
                azlab vm extension list --resource-group "$group" --vm-name "${prefix}_VM" -o json |
                    jq -e 'type=="array" and length==0' >/dev/null || fail 'VM extension inventory differs from this lab.' ;;
            microsoft.network/virtualnetworks)
                jq -e --arg p "$prefix" '.properties |
                    all(.subnets[]?; .name==$p+"_Subnet") and (.virtualNetworkPeerings // [])==[]' <<<"$body" >/dev/null ||
                    fail 'The VNet contains an unexpected subnet or peering.' ;;
            microsoft.network/networksecuritygroups)
                jq -e --arg p "$prefix" 'all(.properties.securityRules[]?; .name as $n |
                    ["SSH","HTTPS","Deny_Management","Syslog","Telemetry","Egress"] | map($p+"_NSG_"+.) | index($n)!=null)' <<<"$body" >/dev/null ||
                    fail 'The NSG contains an unexpected rule.' ;;
        esac
    done <"$work/resources"
}
destroy_lab() {
    local before after choice remaining
    get_stack
    before=$(snapshot)
    case $(jq -r '.status' <<<"$before") in Succeeded|Failed|Canceled) ;; *) fail 'Wait for the current stack operation.' ;; esac
    group_exists
    if [[ $group_present == true ]]; then group_owned "$instance"; check_children "$before"; fi
    heading 'Azure lab to delete'
    field 'Stack' "$stack"
    field 'Resource group' "$group"
    field 'Subscription / region' "$subscription_name ($subscription) / $region"
    field 'Stack status' "$(jq -r .status <<<"$before")"
    printf '  Registered resources (group retained):\n'
    jq -r '.ids[] | "    "+.' <<<"$before"
    printf '  Deletes the managed VM and its two disks when present. Keeps the resource group.\n'
    printf '\n  1) Delete\n  2) Cancel\n'
    while true; do
        choice=$(prompt 'Delete choice' 1) || choice=2
        case $choice in 1) break ;; 2) printf 'Destroy cancelled.\n'; return ;; *) printf 'Choose 1 or 2.\n' ;; esac
    done
    after=$(snapshot)
    [[ $after == "$before" ]] || fail 'The stack changed during review. Run Destroy again.'
    group_exists
    if [[ $group_present == true ]]; then group_owned "$instance"; check_children "$after"; fi
    # Azure enforces the managed inventory. A group-wide delete could cascade to unrelated resources.
    azlab stack sub delete --id "$stack_id" --action-on-unmanage deleteResources --yes -o none
    group_exists
    if [[ $group_present == true ]]; then
        group_owned "$instance"
        remaining=$(azlab resource list --resource-group "$group" -o json)
        jq -e 'type=="array"' <<<"$remaining" >/dev/null || fail 'Unable to verify remaining resources.'
        if ! jq -e --arg p "$prefix" 'all(.[]; (.name|ascii_downcase|startswith(($p|ascii_downcase)+"_")|not))' <<<"$remaining" >/dev/null; then
            jq -r '.[].id' <<<"$remaining"
            fail 'The stack was removed, but lab-named resources remain. Inspect their ownership in Azure.'
        fi
    fi
    printf 'Stack deleted. The resource group is retained for safe reuse.\n'
}

while [[ ${1:-} == --* ]]; do
    [[ $# -ge 2 ]] || fail "Missing value for $1"
    case $1 in
        --username) [[ $2 =~ ^[A-Za-z][A-Za-z0-9]{0,23}$ && -z $guide_username ]] || fail 'Invalid or duplicate username.'; guide_username=$2 ;;
        --public-ip) [[ -z $guide_ip ]] || fail 'Duplicate public IP.'; guide_ip=$(public_ip "$2")/32 ;;
        *) fail "Unknown option: $1" ;;
    esac
    shift 2
done
[[ $# -le 1 ]] || fail 'Choose create, verify or destroy.'
action=${1:-menu}
case $action in menu|create|verify|destroy) ;; *) fail 'Choose create, verify or destroy.' ;; esac
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
while true; do
    selected=$action
    if [[ $action == menu ]]; then
        heading 'FortiAIOps Azure Cloud Shell'
        printf '  1) Create\n  2) Verify\n  3) Destroy\n  0) Exit\n'
        choice=$(prompt 'Selection' 1) || exit 0
        case $choice in 1) selected=create ;; 2) selected=verify ;; 3) selected=destroy ;; 0) exit 0 ;; *) continue ;; esac
    fi
    lookup_target
    case $selected in create) create_lab ;; verify) verify_lab ;; destroy) destroy_lab ;; esac
    [[ $action == menu ]] || break
done
