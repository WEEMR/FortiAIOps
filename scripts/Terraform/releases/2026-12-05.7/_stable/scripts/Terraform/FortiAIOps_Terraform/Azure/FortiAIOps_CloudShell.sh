#!/usr/bin/env bash
# Azure Cloud Shell (Bash). Use the adjacent verified ARM JSON or its immutable release.
set +x
set +a
unset az_lab_password
set -euo pipefail
umask 077
export AZURE_CORE_COLLECT_TELEMETRY=no AZURE_LOGGING_ENABLE_LOG_FILE=no
export AZURE_CORE_ONLY_SHOW_ERRORS=yes
release_version=2026-12-05.5
deployment_estimate_seconds=180
startup_estimate_seconds=900
template_sha=bb0ae5edc32e776d7c8308cc570faea2a8a2e3eb5652e73798847ee3c7ce9617
image=fortinet:fortinet-fortiaiops:fortinet_fortiaiops-vm
family=FortiAIOps-Bicep-v1
# Azure stack APIs use lower camel case. Keep one display spelling across the lifecycle.
stack_states='["Initializing","Creating","Validating","Waiting","Deploying","Running","Updating","UpdatingDenyAssignments","DeletingResources","Deleting","Canceling","Succeeded","Failed","Canceled"]'
guide_username= guide_ip= username= region=eastus
uuid_re='^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$'

value_color= heading_color= prompt_color= quiet_color= confirm_color= success_color= error_color= reset=
if [[ -t 1 && -t 2 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
    heading_color=$'\033[1;36m'
    prompt_color=$'\033[36m'
    value_color=$'\033[1;36m'
    confirm_color=$'\033[33m'
    success_color=$'\033[32m'
    error_color=$'\033[31m'
    reset=$'\033[0m'
    case "$TERM/${COLORTERM:-}" in
        *256color*|*direct*|*/truecolor|*/24bit)
            heading_color=$'\033[1;38;5;110m'
            prompt_color=$'\033[38;5;110m'
            value_color=$'\033[1;38;5;117m'
            quiet_color=$'\033[38;5;245m'
            confirm_color=$'\033[38;5;179m'
            success_color=$'\033[38;5;108m'
            error_color=$'\033[38;5;167m' ;;
    esac
fi

heading() { printf '\n%s%s%s\n' "$heading_color" "$1" "$reset"; }
# A foreground Azure command is still responsible for every operation and exit status.
# The display reads its messages on a pipe and reads single keys from the original TTY.
live_pid=
live_state() {
    [[ -z $live_pid ]] || printf '%s\n' "$1" >"$work/display-state"
}
end_live() {
    [[ -n $live_pid ]] || return 0
    case ${1:-0} in
        0) ;;
        129|130|143) live_state Interrupted ;;
        *) live_state Failed ;;
    esac
    exec >&3 2>&4 3>&- 4>&-
    wait "$live_pid" || :
    live_pid=
}
start_live() {
    [[ -t 0 && -t 1 && -t 2 && -n $reset ]] || return 0
    python3 -c 'import os,sys; sys.exit(os.tcgetpgrp(0) != os.getpgrp())' || return 0
    printf 'Checking\n' >"$work/display-state"
    mkfifo "$work/display"
    exec 3>&1 4>&2 5<&0
    live_display "$1" "$2" <"$work/display" >&3 2>&4 &
    live_pid=$!
    exec >"$work/display" 2>&1 5<&-
    rm -f -- "$work/display"
}
live_display() {
    ui_python '
import json, math, os, select, signal, subprocess, sys, tempfile, time
import fortiaiops_ui as ui

operation, steps, prefix, group_id, subscription, seconds, state_file = sys.argv[1:]
create = operation == "Create"
budget, steps = int(seconds), int(steps)
target = group_id.rsplit("/", 1)[1]
groups = {
    "Network": [("Microsoft.Network/virtualNetworks", "VNET"), ("Microsoft.Network/networkSecurityGroups", "NSG"),
                ("Microsoft.Network/networkInterfaces", "NIC")],
    "Appliance": [("Microsoft.Compute/virtualMachines", "VM"), ("Microsoft.Compute/disks", "OS_Disk"),
                  ("Microsoft.Compute/disks", "Data_Disk")],
    "Public IP": [("Microsoft.Network/publicIPAddresses", "PIP")],
}
expected = {label: {f"{group_id}/providers/{kind}/{prefix}_{suffix}".casefold() for kind, suffix in members}
            for label, members in groups.items()}
started = time.monotonic()
submitted = None
state, completed = "Checking", 0
expanded = False
frame = ui.Frame(fullscreen=True)
pending = None
next_poll = 0
inventory = dict.fromkeys([*groups, "Resource group"], "Checking")
messages = bytearray()
rich = "256color" in os.getenv("TERM", "") or os.getenv("COLORTERM") in ("truecolor", "24bit")

def poll_start(kind):
    global pending, deadline, query, next_poll
    query = kind
    args = (["group", "exists", "--name", target] if kind == "group" else
            ["resource", "list", "--resource-group", target, "--query", "[].id"])
    output.seek(0)
    output.truncate()
    try:
        pending = subprocess.Popen(["az", *args, "--subscription", subscription, "--only-show-errors", "-o", "json"],
                                   stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.DEVNULL)
    except OSError:
        inventory.update(dict.fromkeys(inventory, "Unavailable"))
        next_poll = time.monotonic() + 5
        return
    deadline = time.monotonic() + 8

def poll_stop():
    global pending
    if pending is not None:
        if pending.poll() is None:
            pending.kill()
        pending.wait()
        pending = None

def poll_inventory(now):
    global pending, next_poll
    if pending is None:
        if now >= next_poll:
            poll_start("group")
        return
    if pending.poll() is None and now < deadline:
        return
    if pending.poll() is None:
        pending.kill()
    ok = pending.wait() == 0
    pending = None
    next_poll = now + 5
    try:
        output.seek(0)
        data = json.load(output) if ok else None
        if query == "group" and type(data) is bool:
            inventory["Resource group"] = "Present" if data else "Absent"
            if data:
                poll_start("resources")
                return
            ids = set()
        elif query == "resources" and isinstance(data, list) and all(isinstance(i, str) for i in data):
            ids = {i.casefold() for i in data}
        else:
            raise ValueError()
        for label, names in expected.items():
            inventory[label] = f"{len(ids & names)}/{len(names)} present"
    except (ValueError, UnicodeError):
        for label in inventory:
            if query == "group" or label != "Resource group":
                inventory[label] = "Unavailable"

def read_state():
    global state, completed, submitted
    with open(state_file, encoding="ascii") as stream:
        status = stream.read().strip()
    if not status or state == status:
        return
    if create and submitted is None:
        submitted = time.monotonic()
    if status == "Deleting":
        completed = 1
    elif status == "Cleaning up":
        completed = max(0, steps - 1)
    elif status == "Succeeded":
        completed = steps
    state = status

def rows(now, finished=False):
    columns, height = os.get_terminal_size(1)
    width = max(1, columns - 1)
    elapsed = ui.clock(int(now - started))
    owner = prefix.split("_")[0]
    label = operation + "  "
    visible = prefix[:max(0, width - len(label))]
    if visible.startswith(owner):
        accent = "1;38;5;117" if rich else "1;36"
        visible = f"\033[{accent}m{owner}\033[0m" + visible[len(owner):]
    label = label[:width] + visible
    error = state in ("Failed", "Canceled", "Unconfirmed", "Create failed", "Interrupted")
    if create:
        age = max(0, now - submitted) if submitted is not None else 0
        pct = 100 if state == "Succeeded" else min(99, int(100 * age / budget))
    else:
        pct = 100 * completed // steps
    status = state if error else f"{pct}%  {state}"
    timer = f"{elapsed} elapsed"
    if not create:
        timer += f"  {completed}/{steps} steps"
    if create and not error and state != "Succeeded":
        remaining = max(0, math.ceil(budget - age))
        if remaining:
            timer += f"  {ui.clock(remaining)} est. left"
    bar_width = min(32, width - len(status) - 2)
    bar = ""
    if bar_width >= 3:
        bar = ui.track(bar_width, pct / 100, now - started, failed=error) + "  "
    lines = [label, bar + status[:width], timer[:width]]
    if finished:
        return lines
    if expanded:
        for label, info in inventory.items():
            if width < 27:
                label = "Group" if label == "Resource group" else label
                lines.append(f"{label:<10}{info}"[:width])
            else:
                lines.append(f"{label:<15}{info}"[:width])
    return lines[:max(0, height-2)] + [ui.board_hint(expanded, width)]

def close_display(*_):
    raise KeyboardInterrupt

fd = 5
signal.signal(signal.SIGINT, signal.SIG_IGN)  # The foreground launcher owns cancellation.
for sig in (signal.SIGTERM, signal.SIGHUP):
    signal.signal(sig, close_display)
with tempfile.TemporaryFile() as output, ui.single_key_mode(fd):
    try:
        sys.stdout.write("\033[?1049h\033[?25l")
        while True:
            read_state()
            now = time.monotonic()
            if expanded:
                poll_inventory(now)
            frame.paint(rows(now))
            ready, _, _ = select.select([0, fd], [], [], 0.25)
            if 0 in ready:
                chunk = os.read(0, 65536)
                if not chunk:
                    read_state()
                    break
                messages.extend(chunk)
            if fd in ready:
                changed = ui.board_key(expanded, os.read(fd, 256))
                if changed != expanded:
                    expanded = changed
                    if not expanded:
                        poll_stop()
                    next_poll = 0
    except KeyboardInterrupt:
        pass
    finally:
        poll_stop()
        sys.stdout.write("\033[?25h\033[?1049l")
        sys.stdout.flush()
    if state in ("Succeeded", "Failed", "Canceled", "Create failed", "Unconfirmed", "Interrupted"):
        print("\n".join(rows(time.monotonic(), finished=True)), flush=True)
    sys.stdout.buffer.write(messages)
' "$1" "$2" "$prefix" "$gid" "$subscription" "$deployment_estimate_seconds" "$work/display-state"
}

activity_pid=
end_activity() {
    [[ -n $activity_pid ]] || return 0
    kill "$activity_pid" 2>/dev/null || :
    wait "$activity_pid" 2>/dev/null || :
    activity_pid=
    if [[ -t 2 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then printf '\r\033[K' >&2; fi
}
activity() {
    end_activity
    [[ -z $live_pid ]] || return 0
    printf '  %s ...\n' "$1" >&2
    # Only the display runs in the background. All Azure operations stay in the foreground.
    python3 -c '
import os, sys, time
terminal = sys.stderr.isatty() and os.getenv("TERM", "dumb") != "dumb" and "NO_COLOR" not in os.environ
start = time.monotonic()
while True:
    time.sleep(1 if terminal else 15)
    seconds = int(time.monotonic() - start)
    elapsed = f"{seconds // 60}:{seconds % 60:02d} elapsed"
    if terminal:
        print("\r  " + elapsed, end="", file=sys.stderr, flush=True)
    else:
        print(f"  {sys.argv[1]} ... {elapsed}", file=sys.stderr, flush=True)
' "$1" </dev/null >/dev/null &
    activity_pid=$!
}
field_width=22
field()   { printf '  %-*s %s%s%s\n' "$field_width" "$1" "${3:-}" "$2" "${3:+$reset}"; }
note()    { printf '  %s%s%s\n' "$quiet_color" "$1" "$reset"; }
success() { printf '\n%s%s%s\n' "$success_color" "$1" "$reset"; }
fail()    { printf '\n%s%s%s\n' "$error_color" "$*" "$reset" >&2; exit 1; }

prompt() {
    local label=$1 default=${2:-} color=${3:-$prompt_color} value
    printf '  %s%s%s' "$color" "$label" "$reset" >&2
    if [[ -n $default ]]; then printf ' [%s%s%s]' "${4:-}" "$default" "${4:+$reset}" >&2; fi
    printf ': ' >&2
    IFS= read -r value || return 1
    printf '%s' "${value:-$default}"
}

# Fixed choices accept the same number on a pipe, a basic terminal or an interactive TTY.
choose() {
    local label=$1 default=$2
    shift 2
    if [[ ! -t 0 || ! -t 2 || ${TERM:-dumb} == dumb || -n ${NO_COLOR+x} ]]; then
        printf '  %s\n' "$@" >&2
        prompt "$label" "$default"
        return
    fi
    python3 "$work/fortiaiops_ui.py" menu "$label" "$default" "$prompt_color" "$reset" "$@"
}

# Decorate display values only. Identity comparisons and CLI arguments use the original strings.
lab_name() {
    local actual=/$1 lower marker
    if [[ -n $value_color ]]; then
        lower=$(printf '%s' "$username" | tr 'A-Z' 'a-z')
        for marker in "$username" "$lower"; do
            actual=${actual//\/"${marker}_"/\/"$value_color$marker${reset}_"}
        done
    fi
    printf '%s' "${actual#/}"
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
    username=$(prompt 'Username' "${username:-$guide_username}" "$prompt_color" "$value_color")
}
read_vm_password() {
    local entered label="  ${prompt_color}VM password${reset}" keep=no status
    export -n entered
    if [[ -n $az_lab_password ]]; then label+=' [Enter to keep]'; keep=yes; fi
    # Read one line without buffering later menu answers. The value returns only through a pipe.
    entered=$(python3 -c '
import sys

try:
    with open(0, "rb", buffering=0, closefd=False) as source:
        while True:
            print(sys.argv[1] + ": ", end="", file=sys.stderr, flush=True)
            line = source.readline()
            if not line.endswith(b"\n"):
                sys.exit(1)
            value = line[:-1]
            if value or sys.argv[2] == "yes":
                sys.stdout.buffer.write(value)
                break
            print("  Enter an Azure VM provisioning password, or press Ctrl+C to cancel.", file=sys.stderr)
except KeyboardInterrupt:
    print("\nCreate cancelled.", file=sys.stderr)
    sys.exit(130)
' "$label" "$keep") || {
        status=$?
        if [[ $status == 130 ]]; then exit 130; fi
        fail 'Create cancelled.'
    }
    az_lab_password=${entered:-$az_lab_password}
}
choose_create_settings() {
    local choice
    username=${username:-$guide_username}
    create_ip=$guide_ip
    heading 'Create settings'
    if [[ -n $username && -n $create_ip ]]; then
        field 'Azure region' "$region"
        field 'Username' "$username" "$value_color"
        field 'Public IPv4' "$create_ip" "$value_color"
        read_vm_password
        printf '\n'
        while true; do
            choice=$(choose 'Use these settings' 1 '1) Continue' '2) Edit settings') || fail 'Create cancelled.'
            case $choice in
                1) return ;;
                2) break ;;
                *) printf 'Choose 1 or 2.\n' ;;
            esac
        done
    fi
    prompt_identity
    create_ip=$(prompt 'Public IPv4' "$create_ip" "$prompt_color" "$value_color")
    create_ip=$(public_ip "$create_ip")
    read_vm_password
}
lookup_target() {
    if [[ $selected == create ]]; then
        choose_create_settings
        create_ip=$(public_ip "$create_ip")
    elif [[ $action == destroy-review || $action == verify-review ]]; then
        username=$guide_username
    else
        prompt_identity
    fi
    [[ $region =~ ^[a-z][a-z0-9]{1,31}$ ]] || fail 'Enter the Azure region identifier, for example eastus.'
    [[ $username =~ ^[A-Za-z][A-Za-z0-9]{0,23}$ ]] || fail 'Use 1–24 letters or digits, starting with a letter.'
    if [[ $selected == create || $selected == destroy* ]]; then activity 'Reading the Azure subscription'; fi
    account=$(az account show --only-show-errors -o json)
    end_activity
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
    azlab stack sub list --query '[].{name:name,location:location}' -o json |
        jq -ec --arg current "$1-" --arg legacy "${2:-$1}-" '
            def matches_prefix($p): (.name | ascii_downcase) | startswith($p | ascii_downcase);
            if type != "array" then error("Invalid Azure stack inventory") else
                [.[] | select(matches_prefix($current) or matches_prefix($legacy))]
                | sort_by([(matches_prefix($current) | not), .name, .location])
            end'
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
    v=$(prompt 'VNet CIDR' "$vnet") || return 1
    [[ $vnet != "$subnet" ]] || default_subnet=$v
    s=$(prompt 'Subnet CIDR' "$default_subnet") || return 1
    ip=$(prompt 'Private IPv4' "$private_ip") || return 1
    m=$(prompt 'Management IPv4' "$management/32" "$prompt_color" "$value_color") || return 1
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
    # Bash builtin printf writes only to stdin. The CLI receives a file path, never the value.
    printf '%s' "$az_lab_password" | jq -eRs --arg username "$username" --arg location "$region" \
        --arg managementIPv4 "$management" --arg imageVersion "$version" --arg labInstance "$instance" \
        --argjson dataDiskGiB "$data_gib" --arg vnetCidr "$vnet" --arg subnetCidr "$subnet" --arg privateIP "$private_ip" '
        . as $p | $ARGS.named + {adminPassword:$p} | map_values({value:.}) | {parameters:.}' >"$work/params.json" ||
        fail 'Could not prepare the deployment parameters.'
}
create_error_codes() {
    # Azure diagnostics can contain submitted values. Emit only recognized service codes.
    jq -Rrs '
        [scan("\\b(?:DeploymentStackTenantRegistrationFailed|AuthorizationFailed|DenyAssignmentAuthorizationFailed|LinkedAuthorizationFailed|RequestDisallowedByPolicy|SubscriptionNotRegistered|MissingSubscriptionRegistration|MarketplacePurchaseEligibilityFailed|VMMarketplaceInvalidInput|SkuNotAvailable|AllocationFailed|OperationNotAllowed|QuotaExceeded|InvalidTemplateDeployment|InvalidTemplate|InvalidParameter)\\b")]
        | unique | join(", ")'
}
report_create_failure() {
    local name=$1 codes=$2 stack_resource=$sid_base/$1
    if [[ -z $codes ]]; then
        activity 'Reading the Azure failure details'
        codes=$(azlab monitor activity-log list --resource-id "$stack_resource" --status Failed --offset 2h \
            --max-events 10 --query '[].properties.statusMessage' -o tsv 2>/dev/null | create_error_codes) || codes=
        end_activity
    fi
    printf 'Create did not complete. Stack: %s\n' "$name" >&2
    if [[ -n $codes ]]; then printf 'Azure error: %s\n' "$codes" >&2; fi
    if [[ $codes == *DeploymentStackTenantRegistrationFailed* ]]; then
        printf 'Azure could not register this tenant even with normal Azure permissions. Give Azure support the correlation ID from the failed Activity Log entry.\n' >&2
    fi
    printf 'See this stack’s failed operation in the subscription Activity Log. If a stack exists, use Verify or review it in Destroy.\n' >&2
    return 1
}
submit_stack() {
    local response
    if response=$(azlab stack sub create --name "$name" --location "$region" --template-file "$work/template.json" \
        --parameters "$work/params.json" --action-on-unmanage deleteResources --deny-settings-mode none \
        --tags "LabAccess=AzureRBAC" "Owner=$username" "ManagedBy=$family" "LabInstance=$instance" \
        --query 'properties.provisioningState || provisioningState' -o tsv </dev/null 2>&1); then
        # Only the selected service state can reach the progress renderer.
        printf '%s\n' "$response" | jq -Rrs --argjson states "$stack_states" '
            [split("\n")[] | rtrimstr("\r") | ascii_downcase as $value |
             $states[] | select(ascii_downcase == $value)] | last // "Unconfirmed"'
    else
        printf '%s' "$response" | create_error_codes >"$work/create-codes"
        printf 'Create failed\n'
        return 1
    fi
}
stack_progress() {
    ui_python '
import json
import math
import os
import select
import shutil
import subprocess
import sys
import time
import fortiaiops_ui as ui

seconds, subscription, stack, spellings, live = sys.argv[1:]
budget = int(seconds)
states = {s.casefold(): s for s in json.loads(spellings)}
terminal_states = {"Succeeded", "Failed", "Canceled"}
interactive = sys.stdout.isatty()
term = os.getenv("TERM", "dumb")
color = interactive and term != "dumb" and "NO_COLOR" not in os.environ
start = time.monotonic()
previous_width = 0

def draw(state, elapsed, final=False):
    global previous_width
    if live:
        with open(live, "w", encoding="ascii") as status:
            status.write(state)
        return
    remaining = max(0, math.ceil(budget - elapsed))
    terminal_error = final and state != "Succeeded"
    pct = (100 if final else min(99, int(100 * elapsed / budget)))
    label = "Azure stack"
    duration = ui.clock(int(elapsed)) + " elapsed" if final or not remaining else ui.clock(remaining) + " left"
    value = "" if terminal_error else f"{pct}%"
    detail = "  ".join(s for s in (value, state, duration) if s)
    if not interactive:
        print(f"{label}  {detail}", flush=True)
        return
    columns = max(1, shutil.get_terminal_size((80, 24)).columns - 1)
    prefix = label + "  " if columns >= 70 else ""
    gap = "  "
    width = min(42, columns - len(prefix + detail + gap))
    if width < 5:
        prefix, gap = "", " "
        short_time = ui.clock(int(elapsed)) if final else ui.clock(remaining)
        if not final and not remaining:
            short_time = "+" + ui.clock(int(elapsed))
        detail = " ".join(s for s in (value, state, short_time) if s)
        if len(detail) > columns:
            detail = state if terminal_error else f"{value} {short_time}"
        width = columns - len(detail + gap)
    if width >= 3:
        line = prefix + ui.track(width, pct / 100, elapsed, failed=terminal_error) + gap + detail
    else:
        line = detail[:columns]
    if not color:
        used = len(line)
        line = line.ljust(min(columns, previous_width))
        previous_width = used
    print(("\r\033[2K" if color else "\r") + line, end="\n" if final else "", flush=True)

def stack_timer():
    poll_command = ["az", "stack", "sub", "show", "--subscription", subscription, "--name", stack,
                    "--only-show-errors", "--query", "properties.provisioningState || provisioningState", "-o", "tsv"]
    pending = None
    state = "Submitting"
    last_report = None
    next_poll, next_report = start + 1, start
    try:
        while True:
            now = time.monotonic()
            if interactive or state != last_report or now >= next_report:
                draw(state, now - start)
                last_report, next_report = state, now + 30
            if select.select([sys.stdin], [], [], 0.5)[0]:
                result = sys.stdin.readline().strip()
                if result not in terminal_states and result != "Create failed":
                    try:
                        reply = subprocess.run(poll_command, capture_output=True, text=True,
                                               stdin=subprocess.DEVNULL, timeout=5)
                        checked = states.get(reply.stdout.strip().casefold()) if reply.returncode == 0 else None
                    except subprocess.TimeoutExpired:
                        checked = None
                    result = checked if checked in terminal_states else "Unconfirmed"
                draw(result, time.monotonic() - start, True)
                return 0 if result == "Succeeded" else (2 if result == "Unconfirmed" else 1)
            now = time.monotonic()
            if pending is None and now >= next_poll:
                pending = subprocess.Popen(poll_command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                           stderr=subprocess.DEVNULL, text=True)
                deadline = now + 5
            if pending is not None and (pending.poll() is not None or now >= deadline):
                if pending.poll() is None:
                    pending.kill()
                reply, _ = pending.communicate()
                observed = states.get(reply.strip().casefold()) if pending.returncode == 0 else None
                state = "Finishing" if observed == "Succeeded" else (observed or "Awaiting status")
                pending, next_poll = None, now + 12
    finally:
        if pending is not None:
            if pending.poll() is None:
                pending.kill()
            pending.communicate()

try:
    sys.exit(stack_timer())
except KeyboardInterrupt:
    print()
    sys.exit(130)
' "$deployment_estimate_seconds" "$subscription" "$name" "$stack_states" "${live_pid:+$work/display-state}"
}

show_startup_estimate() {
    heading 'Appliance startup'
    note 'Allow about 15 minutes for FortiAIOps to initialize. Verify shows VM status and the console URL.'
    [[ -t 0 && -t 1 ]] || return 0
    note 'Press Enter to skip the startup timer.'
    python3 "$work/fortiaiops_ui.py" startup "$startup_estimate_seconds" \
        'Startup estimate elapsed. Use Verify for VM status and the console URL.' \
        'Startup timer skipped. Use Verify for VM status and the console URL.'
}
show_review() {
    python3 - "$username" "$subscription_name" "$subscription" "$region" "$version" "$data_gib" \
        "$management/32" "$vnet" "$subnet" "$private_ip" "$heading_color" "$value_color" "$reset" <<'PY'
import os
import re
import sys
import unicodedata

(user, subscription, subscription_id, region, version, data_gib, management,
 vnet, subnet, address, heading, accent, reset) = sys.argv[1:]
subscription = "".join(c if c.isprintable() else " " for c in subscription)

def field(label, value):
    return f"{label:<17}  {value}"

def title(text):
    return heading + text + reset

def cells(text):
    plain = re.sub(r"\033\[[0-9;]*m", "", text)
    return sum(0 if unicodedata.combining(c) else 2 if unicodedata.east_asian_width(c) in ("F", "W") else 1 for c in plain)

def named(suffix):
    return accent + user + reset + "_FortiAIOps_" + suffix

# East US PAYG estimate. The image OS is estimated at E3; data uses E10 or E20.
storage_monthly = 1.20 + {"100": 9.60, "500": 38.40}[data_gib]
hourly = 0.338 + 0.005 + storage_monthly / 730
left = [
    title("Review Azure lab"), field("Subscription", subscription),
    field("Subscription ID", subscription_id), field("Region", region),
    field("Resource group", named("RG")), "",
    field("VM", named("VM")), field("Size", "Standard_F8s_v2"),
    field("Marketplace image", "FortiAIOps " + version),
    field("OS / data disks", f"Image size / {data_gib} GiB"),
]
right = [
    title("Network"), field("Management IPv4", accent + management + reset),
    field("VNet", vnet), field("Subnet", subnet), field("Private IPv4", address), "",
    title("Estimated cost (East US, USD)"), field("Per hour", f"${hourly:.2f}"),
    field("Per day", f"${hourly * 24:.2f}"), "VM, Standard SSDs and one public IPv4.",
]
if region != "eastus":
    right.append(f"Rates in {region} may differ.")
width = os.get_terminal_size().columns if sys.stdout.isatty() else 0
left_width = max(map(cells, left))
print()
if 2 + left_width + 5 + max(map(cells, right)) < width:
    divider = "┊" if "utf" in sys.stdout.encoding.lower() else ":"
    for i in range(max(len(left), len(right))):
        a = left[i] if i < len(left) else ""
        b = right[i] if i < len(right) else ""
        print(f"  {a}{' ' * (left_width - cells(a))}  {divider}  {b}".rstrip())
else:
    for line in left + [""] + right:
        print("  " + line if line else "")
PY
}

deployment_details() {
    local choice disk_choice current field_width=18
    while true; do
        heading 'Deployment details'
        field 'VM' "$(lab_name "${prefix}_VM")"
        field 'Marketplace image' "$image:$version"
        field 'Size' 'Standard_F8s_v2'
        field 'VM username' "$username" "$value_color"
        field 'OS disk' 'Image size, Standard SSD LRS'
        field 'Data disk' "$data_gib GiB, Standard SSD LRS"
        field 'Boot diagnostics' 'Azure-managed storage'
        heading 'Access'
        field 'SSH / HTTPS' "TCP 22, 443 from $value_color$management/32$reset"
        field 'Syslog / telemetry' 'UDP 514, 4013 from all IPv4 sources'
        field 'Public IP' 'Standard, static IPv4'
        heading 'On Destroy'
        note 'Deletes the managed VM, its disks and lab network resources.'
        note 'The stack-owned group is removed only when it is empty.'
        choice=$(choose 'Details choice' 1 '1) Back to review' '2) Network settings' '3) Data disk size') || return 1
        case $choice in
            1) return 0 ;;
            2) choose_network || return 1; return 0 ;;
            3)
                current=1
                [[ $data_gib != 500 ]] || current=2
                while true; do
                    disk_choice=$(choose 'Data disk' "$current" '1) 100 GiB' '2) 500 GiB' '3) Back') || return 1
                    case $disk_choice in
                        1) data_gib=100; return 0 ;;
                        2) data_gib=500; return 0 ;;
                        3) break ;;
                        *) note 'Choose 1, 2, or 3.' ;;
                    esac
                done ;;
            *) note 'Choose 1, 2, or 3.' ;;
        esac
    done
}

create_lab() {
    local az_lab_password=
    lookup_target
    local management=$create_ip vnet=10.250.17.0/24 subnet=10.250.17.0/24 private_ip=10.250.17.10
    local version instance name choice codes
    local data_gib=100 admin_user
    admin_user=$(printf '%s' "$username" | tr 'A-Z' 'a-z')
    case $admin_user in
        administrator|admin|user|user1|test|user2|test1|user3|admin1|a|actuser|adm|admin2|aspnet|backup|console|david|guest|john|owner|root|server|sql|support|sys|test2|test3|user4|user5|video)
            fail 'Azure reserves that VM provisioning username. Choose another lab username.' ;;
    esac
    activity 'Checking the ARM template and Marketplace prerequisites'
    get_template
    prerequisites
    activity 'Checking the resource group and existing stacks'
    create_scope
    end_activity
    instance=$(python3 -c 'import uuid; print(uuid.uuid4())')
    name=$prefix-$instance
    while true; do
        show_review
        choice=$(choose 'Review choice' 1 '1) Create' '2) Cancel' '3) Network settings' '4) Deployment details') || choice=2
        case $choice in
            1) break ;;
            2) printf 'Create cancelled.\n'; return ;;
            3) choose_network || { printf 'Create cancelled.\n'; return; } ;;
            4) deployment_details || { printf 'Create cancelled.\n'; return; } ;;
            *) note 'Choose 1, 2, 3, or 4.' ;;
        esac
    done
    start_live Create 1
    activity 'Rechecking the deployment scope'
    secure_parameters
    create_scope
    end_activity
    if [[ -z $live_pid ]]; then printf 'Creating %s ...\n' "$(lab_name "$name")"; fi
    : >"$work/create-codes"
    local result=0
    if [[ -z $live_pid ]]; then note 'Deployment estimate: 3 minutes. Azure confirms completion.'; fi
    submit_stack | stack_progress || result=$?
    rm -f -- "$work/params.json"
    end_live
    if [[ $result == 2 ]]; then
        fail "Azure has not confirmed the final state of $name. Run Verify before trying Create again."
    elif [[ $result != 0 ]]; then
        codes=$(cat "$work/create-codes")
        report_create_failure "$name" "$codes"
        return 1
    fi
    success "$(lab_name "$group") created. Select Verify for access details."
    show_startup_estimate
}
get_stack() {
    local matches count choice selected_stack stack_region entered=$username
    if [[ $selected == destroy* ]]; then activity 'Finding the deployment stack'; fi
    matches=$(stacks "$prefix" "${username}_Bicep_FortiAIOps") || fail 'Cannot read the stack inventory in this subscription.'
    end_activity
    jq -e 'map(.name | ascii_downcase) | length == (unique | length)' <<<"$matches" >/dev/null || fail 'Ambiguous stack inventory. Inspect Deployment stacks in this subscription.'
    count=$(jq length <<<"$matches")
    if (( count == 0 )); then
        stack=
        case $selected in destroy|destroy-review) return ;; esac
        fail 'No deployment stack found for this username in the selected subscription.'
    fi
    choice=1
    if (( count > 1 )); then
        printf 'Choose the lab in this subscription:\n'
        jq -r 'to_entries[] | "  \(.key + 1)) \(.value.name)  (\(.value.location))"' <<<"$matches"
        choice=$(prompt 'Lab' '') || fail 'No lab selected.'
        [[ -n $choice ]] || fail 'No lab selected.'
    fi
    selected_stack=$(jq -ec --arg choice "$choice" 'to_entries[] | select((.key+1|tostring)==$choice) | .value' <<<"$matches") || fail 'No lab selected.'
    stack=$(jq -er '.name' <<<"$selected_stack")
    stack_region=$(jq -er '.location | select(test("^[a-z][a-z0-9]{1,31}$"))' <<<"$selected_stack") || fail 'Invalid stack region.'
    username=${stack%%_*}
    [[ $username =~ ^[A-Za-z][A-Za-z0-9]{0,23}$ ]] || fail 'Invalid stack owner name.'
    jq -en --arg actual "$username" --arg entered "$entered" '($actual|ascii_downcase)==($entered|ascii_downcase)' >/dev/null || fail 'Stack owner name differs from the requested username.'
    case $stack in
        "${username}_FortiAIOps-"*) use_prefix "${username}_FortiAIOps" ;;
        "${username}_Bicep_FortiAIOps-"*) use_prefix "${username}_Bicep_FortiAIOps" ;;
        *) fail 'Unexpected deployment stack name.' ;;
    esac
    if [[ $action == destroy-review || $action == verify-review ]]; then region=$stack_region; fi
    instance=${stack#"$prefix-"}
    [[ $stack == "$prefix-$instance" && $instance =~ $uuid_re ]] || fail 'Unexpected deployment stack name.'
    stack_id=$sid_base/$stack
}
snapshot() {
    # Handle both flattened Azure CLI output and the ARM properties envelope.
    azlab stack sub show --name "$stack" -o json | jq -ec \
        --arg id "$stack_id" --arg owner "$username" --arg family "$family" --arg instance "$instance" \
        --arg region "$region" --arg gid "$gid" --arg p "$prefix" --argjson states "$stack_states" '
        select((.id|ascii_downcase)==($id|ascii_downcase) and .location==$region and
            .tags.Owner==$owner and .tags.ManagedBy==$family and .tags.LabInstance==$instance)
        | (.properties // .) as $s
        | ($s.provisioningState | strings | ascii_downcase) as $raw
        | ([$states[] | select(ascii_downcase == $raw)][0] // "Unconfirmed") as $status
        | ($gid+"/providers/") as $base
        | ([$gid, ($base+"Microsoft.Network/virtualNetworks/"+$p+"_VNET"),
            ($base+"Microsoft.Network/virtualNetworks/"+$p+"_VNET/subnets/"+$p+"_Subnet"),
            ($base+"Microsoft.Network/networkSecurityGroups/"+$p+"_NSG"),
            ($base+"Microsoft.Network/networkInterfaces/"+$p+"_NIC"),
            ($base+"Microsoft.Network/publicIPAddresses/"+$p+"_PIP"),
            ($base+"Microsoft.Compute/virtualMachines/"+$p+"_VM"),
            ($base+"Microsoft.Resources/deployments/"+$p+"_Deployment")] | map(ascii_downcase)) as $allowed
        | select(($s.deploymentScope==null or ($s.deploymentScope|ascii_downcase)==($gid|split("/resourceGroups/")[0]|ascii_downcase))
            and (if .tags.LabAccess=="AzureRBAC" then
                ($s.denySettings.mode|ascii_downcase)=="none" and ($s.denySettings.applyToChildScopes // false)==false
              else .tags.LabAccess==null and ($s.denySettings.mode|ascii_downcase)=="denywriteanddelete"
                and $s.denySettings.applyToChildScopes==true end)
            and ($s.denySettings.excludedPrincipals // [])==[]
            and ((($s.denySettings.excludedActions // [])|map(ascii_downcase)) - ["*/read","microsoft.authorization/locks/delete"])==[] and ($s.bypassStackOutOfSyncError // false)==false)
        | select(($s.resources|type)=="array" or (($s.resources==null) and $status=="Failed"))
        | ([$s.resources[]?.id | ascii_downcase] | sort) as $ids
        | select(($ids-$allowed)==[] and ($ids|unique)==$ids)
        | {instance:$instance,status:$status,access:$s.denySettings.mode,ids:$ids}' ||
        fail 'Stack scope, protections or managed resources differ from the selected Azure lab.'
}
verify_lab() {
    local snap vm power provision pub priv
    get_stack
    snap=$(snapshot)
    heading 'Azure lab'
    field 'Stack' "$(lab_name "$stack")"
    field 'Subscription / region' "$subscription_name ($subscription) / $region"
    field 'Stack status' "$(jq -r .status <<<"$snap")" "$prompt_color"
    group_owned "$instance"
    jq -e --arg vmid "$vmid" '.ids|index($vmid|ascii_downcase)!=null' <<<"$snap" >/dev/null ||
        fail 'The VM is absent from the stack inventory.'
    vm=$(azlab vm show --ids "$vmid" --show-details -o json)
    jq -e --arg id "$vmid" --arg instance "$instance" '(.id|ascii_downcase)==($id|ascii_downcase)
        and .tags.LabInstance==$instance' <<<"$vm" >/dev/null || fail 'The VM identity differs from its stack.'
    power=$(jq -r '.powerState // "unknown"' <<<"$vm")
    provision=$(jq -r '.provisioningState // "unknown"' <<<"$vm")
    field 'VM provisioning / power' "$provision / $power" "$prompt_color"
    field 'VM ID' "$(jq -er '.vmId' <<<"$vm")"
    field 'VM resource ID' "$(lab_name "$vmid")"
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
group_contents() {
    azlab resource list --resource-group "$group" -o json | jq -ec '
        if type == "array" and all(.[]; (.id | type) == "string" and (.id | length) > 0)
        then map(.id) else error("Invalid Azure resource inventory") end'
}
cleanup_group() {
    local remaining deployments active
    activity 'Checking resource group ownership and contents'
    group_exists
    if [[ $group_present == false ]]; then
        end_activity
        success "Resource group $(lab_name "$group") is absent."
        return
    fi
    group_owned "$instance"
    active=$(stacks "$prefix")
    if [[ $(jq length <<<"$active") != 0 ]]; then
        fail 'Another deployment stack is present. The resource group was kept.'
    fi
    # Resource listings omit deployment history. A foreign or active deployment
    # can still be writing into a group that currently appears empty.
    deployments=$(azlab deployment group list --resource-group "$group" --query '[].{name:name,state:properties.provisioningState}' -o json)
    if ! jq -e --arg name "${prefix}_Deployment" 'type=="array" and all(.[];
        .name == $name and (.state | IN("Succeeded", "Failed", "Canceled")))' <<<"$deployments" >/dev/null; then
        fail 'The group has another deployment or an unfinished operation. The resource group was kept.'
    fi
    group_owned "$instance"
    remaining=$(group_contents) || fail 'Unable to verify the resource inventory. The resource group was kept.'
    if [[ $(jq length <<<"$remaining") != 0 ]]; then
        end_activity
        printf 'Resource group %s was kept. Remaining resources:\n' "$(lab_name "$group")"
        jq -r '.[] | "    "+.' <<<"$remaining"
        if jq -e --arg p "$prefix" 'any(.[]; split("/") | last | ascii_downcase | startswith(($p|ascii_downcase)+"_"))' <<<"$remaining" >/dev/null; then
            fail 'Lab-named resources remain. Check their ownership in Azure.'
        fi
        return
    fi
    # Azure has no conditional delete-if-empty API. The operator must reserve
    # this dedicated group for the duration of Destroy, including this last call.
    activity 'Deleting the empty resource group'
    azlab group delete --name "$group" --yes -o none || fail 'Azure could not delete the empty resource group. Check its locks and Activity Log.'
    activity 'Confirming resource group deletion'
    group_exists
    [[ $group_present == false ]] || fail 'Azure still reports the resource group. Check its deletion status.'
    end_activity
    success "Resource group $(lab_name "$group") deleted."
}
review_detached_group() {
    # A prior Destroy can finish its stack operation and then lose permission
    # or connectivity before group cleanup. Recover only a tagged, empty lab.
    local candidates target name owner location contents choice
    activity 'Looking for an owned resource group'
    candidates=$(azlab group list --query '[].{name:name,location:location,tags:{Owner:tags.Owner,ManagedBy:tags.ManagedBy,LabInstance:tags.LabInstance,environment:tags.environment}}' -o json |
        jq -ec --arg user "$username" --arg family "$family" '
          def fold: ascii_downcase;
          [.[] | select(.tags.ManagedBy==$family and (.tags.Owner | type)=="string"
              and (.tags.Owner|fold)==($user|fold) and
              (.name == .tags.Owner+"_FortiAIOps_RG" or .name == .tags.Owner+"_Bicep_FortiAIOps_RG")
              and .tags.environment==(.name|rtrimstr("_RG"))+"_LAB")]') || fail 'Cannot inspect the lab resource groups.'
    end_activity
    case $(jq length <<<"$candidates") in
        0) fail 'No deployment stack or owned resource group found for this username.' ;;
        1) target=$(jq -c '.[0]' <<<"$candidates") ;;
        *) jq -r 'to_entries[] | "  \(.key+1)) \(.value.name)  (\(.value.location))"' <<<"$candidates"
           choice=$(prompt 'Group' '') || fail 'No group selected.'
           target=$(jq -ec --arg c "$choice" 'to_entries[] | select((.key+1|tostring)==$c) | .value' <<<"$candidates") || fail 'No group selected.' ;;
    esac
    name=$(jq -er '.name' <<<"$target")
    owner=$(jq -er '.tags.Owner' <<<"$target")
    location=$(jq -er '.location' <<<"$target")
    instance=$(jq -er '.tags.LabInstance' <<<"$target")
    [[ $owner =~ ^[A-Za-z][A-Za-z0-9]{0,23}$ && $location =~ ^[a-z][a-z0-9]{1,31}$ && $instance =~ $uuid_re ]] ||
        fail 'Invalid lab resource group identity.'
    username=$owner
    region=$location
    use_prefix "${name%_RG}"
    activity 'Checking resource group ownership and contents'
    group_owned "$instance"
    contents=$(group_contents) || fail 'Cannot inspect the resource group.'
    [[ $(jq length <<<"$contents") == 0 ]] || fail 'The stack is absent and the group contains resources. The group was kept.'
    end_activity
    heading 'Empty lab resource group to delete'
    field 'Resource group' "$(lab_name "$group")"
    field 'Subscription / region' "$subscription_name ($subscription) / $region"
    note 'Keep other deployments out of this group until Destroy finishes.'
    if confirm_delete; then
        start_live Destroy 1
        live_state 'Cleaning up'
        cleanup_group
        live_state Succeeded
        end_live
    fi
}
confirm_delete() {
    local choice
    printf '\n'
    while true; do
        choice=$(choose 'Delete choice' 1 '1) Delete' '2) Cancel') || choice=2
        case $choice in 1) return 0 ;; 2) printf 'Destroy cancelled.\n'; return 1 ;; *) printf 'Choose 1 or 2.\n' ;; esac
    done
}
destroy_lab() {
    local before after group_managed resource_id
    get_stack
    if [[ -z $stack ]]; then review_detached_group; return; fi
    activity 'Checking stack ownership and attached resources'
    before=$(snapshot)
    case $(jq -r '.status' <<<"$before") in Succeeded|Failed|Canceled) ;; *) fail 'Wait for the current stack operation.' ;; esac
    group_exists
    if [[ $group_present == true ]]; then group_owned "$instance"; check_children "$before"; fi
    end_activity
    heading 'Azure lab to delete'
    field 'Stack' "$(lab_name "$stack")"
    field 'Resource group' "$(lab_name "$group")"
    field 'Subscription / region' "$subscription_name ($subscription) / $region"
    field 'Stack status' "$(jq -r .status <<<"$before")"
    printf '  Registered resources:\n'
    while IFS= read -r resource_id; do
        [[ -z $resource_id ]] || printf '    %s\n' "$(lab_name "$resource_id")"
    done < <(jq -r '.ids[]' <<<"$before")
    note 'Deletes the managed VM and its disks when present.'
    group_managed=$(jq --arg gid "$gid" '.ids | index($gid | ascii_downcase) != null' <<<"$before")
    if [[ $group_managed == true ]]; then
        note 'Deletes the dedicated resource group only if it is empty afterward.'
        note 'Keep other deployments out of this group until Destroy finishes.'
    else
        note 'The stack does not manage the resource group. It will be kept if present.'
    fi
    confirm_delete || return 0
    local steps=2
    if [[ $group_managed == true ]]; then steps=3; fi
    start_live Destroy "$steps"
    activity 'Rechecking stack ownership and attached resources'
    after=$(snapshot)
    [[ $after == "$before" ]] || fail 'The stack changed during review. Run Destroy again.'
    group_exists
    if [[ $group_present == true ]]; then group_owned "$instance"; check_children "$after"; fi
    live_state Deleting
    activity 'Deleting the stack and its managed resources'
    azlab stack sub delete --id "$stack_id" --action-on-unmanage deleteResources --yes -o none ||
        fail 'Azure did not confirm stack deletion. Check the stack before retrying Destroy.'
    end_activity
    success 'Stack deleted.'
    if [[ $group_managed == true ]]; then
        live_state 'Cleaning up'
        cleanup_group
    fi
    live_state Succeeded
    end_live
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
if [[ $action == destroy-review || $action == verify-review ]]; then
    [[ -n $guide_username && -z $guide_ip ]] || fail "Direct ${action%-review} requires --username NAME."
fi
case $action in menu|create|verify|verify-review|destroy|destroy-review) ;; *) fail 'Choose create, verify or destroy.' ;; esac
work=$(mktemp -d)
trap 'result=$?; end_activity; end_live "$result"; rm -rf -- "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
# @embed-terminal-ui
# Generated from distribution/terminal_ui.py at release build time.
cat >"$work/fortiaiops_ui.py" <<'FORTIAIOPS_TERMINAL_UI_PY'
"""Terminal controls embedded in each standalone FortiAIOps CloudShell launcher."""

from contextlib import contextmanager
import math
import os
import select
import shutil
import signal
import sys
import termios
import textwrap
import time


def clock(seconds):
    minutes, seconds = divmod(max(0, int(seconds)), 60)
    return f"{minutes}:{seconds:02d}"


def columns():
    return max(1, shutil.get_terminal_size((80, 24)).columns - 1)


def colors():
    return sys.stdout.isatty() and os.getenv("TERM", "dumb") != "dumb" and "NO_COLOR" not in os.environ


def tint(text, code):
    return f"\033[{code}m{text}\033[0m" if colors() and text else text


def track(width, fraction, elapsed=0, *, failed=False):
    width = max(0, width)
    filled = int(width * max(0, min(1, fraction or 0))) if not failed else 0
    term = os.getenv("TERM", "dumb")
    unicode = sys.stdout.isatty() and term != "dumb" and (sys.stdout.encoding or "").lower().replace("-", "") == "utf8"
    fill, rail = ("━", "─") if unicode else ("=", ".")
    rich = "256color" in term or "direct" in term or os.getenv("COLORTERM") in ("truecolor", "24bit")
    shades = ("38;5;37", "38;5;43", "38;5;79", "38;5;116", "38;5;159") if rich else ("36",)
    result = ""
    for i, shade in enumerate(shades):
        count = (i + 1) * filled // len(shades) - i * filled // len(shades)
        result += tint(fill * count, shade)
    if filled < width and not failed:
        tip = ("◉", "●", "◎", "●")[int(elapsed * 2) % 4] if unicode else ">"
        result += tint(tip, "1;96")
        filled += 1
    return result + tint(rail * (width - filled), "31" if failed else ("38;5;243" if rich else "2"))


def progress_line(label, fraction, value, detail, compact, elapsed, width):
    label = label + "  " if width >= 44 else ""
    cells = min(42, width - len(label) - len(value) - len(detail) - 4)
    if cells < 5:
        return compact[:width]
    bar = track(cells, fraction, elapsed)
    return tint(label, "1") + bar + "  " + tint(value, "1;36") + "  " + detail


def board_hint(expanded, width):
    hints = (("Press D to return to the status strip", "D: Status strip", "D: Strip", "D")
             if expanded else ("Press D to show the resource board", "D: Resource board", "D: Board", "D"))
    return next((hint for hint in hints if len(hint) <= width), "")


def board_key(expanded, keys):
    # A cursor-left escape sequence also ends in D. Only accept individual D/d keys.
    if keys and all(key in b"Dd" for key in keys) and len(keys) % 2:
        return not expanded
    return expanded


class Frame:
    """Repaint the previous lines inline, or at the home position of an alternate screen."""

    def __init__(self, *, fullscreen=False):
        self.fullscreen = fullscreen
        self.previous = []

    def paint(self, lines):
        if lines == self.previous:
            return
        if self.fullscreen:
            text = "\033[H" + "\033[K\n".join(lines) + "\033[K\033[J"
        else:
            up = len(self.previous) - 1
            home = f"\033[{up}A" if up > 0 else ""
            text = "\r" + home + "\033[J" + "\r\n".join(lines)
        self.previous = list(lines)
        print(text, end="", flush=True)


@contextmanager
def single_key_mode(fd):
    saved = termios.tcgetattr(fd)
    mode = saved.copy()
    mode[3] &= ~(termios.ICANON | termios.ECHO)
    mode[6] = saved[6][:]
    mode[6][termios.VMIN], mode[6][termios.VTIME] = 1, 0
    try:
        termios.tcsetattr(fd, termios.TCSANOW, mode)
        yield
    finally:
        termios.tcsetattr(fd, termios.TCSANOW, saved)


def menu(label, default, accent, reset, items, vertical=False):
    ids = [item.split(")", 1)[0] for item in items]
    selected = ids.index(default)
    typed = ""
    fd, out = sys.stdin.fileno(), sys.stderr
    height = 0

    def draw():
        nonlocal height
        width = max(1, (os.get_terminal_size(out.fileno()).columns or 80) - 1)
        lines, row = [], ""
        for i, item in enumerate(items):
            segment = "  " + item + (" <--" if i == selected else "    ")
            if row and (vertical or len(row + segment.rstrip()) > width):
                lines.append(row.rstrip())
                row = ""
            row += segment
        lines.append(row.rstrip())
        hint = f"  {label} [{ids[selected]}]:" if selected is not None else f"  {label}: choose a number"
        lines.extend(["", hint.lstrip() if len(hint) > width else hint])
        lines = [part for line in lines for part in
                 (textwrap.wrap(line, width, replace_whitespace=False, drop_whitespace=False) or [""])]
        if height:
            out.write(f"\r\033[{height - 1}A\033[J")
        height = len(lines)
        display = "\n".join(lines)
        if selected is not None and accent:
            marker = items[selected] + " <--"
            display = display.replace(marker, accent + marker + reset, 1)
        out.write(display)
        out.flush()

    def interrupted(*_):
        raise KeyboardInterrupt

    for sig in (signal.SIGHUP, signal.SIGTERM):
        signal.signal(sig, interrupted)
    with single_key_mode(fd):
        try:
            out.write("\n  Arrow keys or number, then Enter.\n")
            draw()
            while True:
                key = os.read(fd, 1)
                if key in (b"", b"\x04"):
                    return 2
                if key in (b"\n", b"\r"):
                    if selected is not None:
                        print(ids[selected])
                        return 0
                    typed = ""
                elif key == b"\x1b":
                    seq = b""
                    while len(seq) < 2 and select.select([fd], [], [], 0.15)[0]:
                        byte = os.read(fd, 1)
                        if not byte:
                            break
                        seq += byte
                    if seq not in (b"[A", b"OA", b"[B", b"OB", b"[C", b"OC", b"[D", b"OD"):
                        return 2
                    step = -1 if seq[1:] in (b"A", b"D") else 1
                    base = selected if selected is not None else ids.index(default)
                    selected = (base + step) % len(items)
                    typed = ""
                elif key.isdigit():
                    typed += key.decode("ascii")
                    selected = ids.index(typed) if typed in ids else None
                elif key in (b"\x7f", b"\b"):
                    typed, selected = "", None
                else:
                    typed, selected = "?", None
                draw()
        finally:
            out.write("\n")
            out.flush()


def startup(duration):
    """Return True on completion, False when the operator skips the countdown."""
    start = time.monotonic()
    previous_width = 0
    try:
        while True:
            elapsed = time.monotonic() - start
            remaining = max(0, math.ceil(duration - elapsed))
            percent = f"{100 * (duration - remaining) // duration:3d}%"
            width = columns()
            compact = percent.strip() + "  " + clock(remaining) if width >= 10 else clock(remaining)
            line = progress_line("Boot estimate", (duration - remaining) / duration, percent,
                                 clock(remaining) + " left", compact, elapsed, width)
            if width != previous_width and colors():
                print("\r\033[2K", end="")
            print("\r" + line, end="", flush=True)
            previous_width = width
            if remaining == 0:
                return True
            if select.select([sys.stdin], [], [], min(0.5, duration - elapsed))[0]:
                sys.stdin.readline()
                return False
    finally:
        print()


def main(args):
    action, *args = args
    if action in ("menu", "vertical-menu"):
        label, default, accent, reset, *items = args
        return menu(label, default, accent, reset, items, vertical=action == "vertical-menu")
    if action == "startup":
        seconds, *messages = args
        complete = startup(int(seconds))
        if messages:
            print(messages[0 if complete else 1])
        return 0
    raise ValueError("Unknown terminal UI action")


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        sys.exit(130)
FORTIAIOPS_TERMINAL_UI_PY
ui_python() {
    local program=$1
    shift
    python3 -c $'import sys\nsys.path.insert(0, sys.argv.pop(1))\n'"$program" "$work" "$@"
}
# @end-terminal-ui
while true; do
    selected=$action
    if [[ $action == menu ]]; then
        heading 'FortiAIOps Azure Cloud Shell'
        choice=$(choose 'Selection' 1 '1) Create' '2) Verify' '3) Destroy' '0) Exit') || exit 0
        case $choice in 1) selected=create ;; 2) selected=verify ;; 3) selected=destroy ;; 0) exit 0 ;; *) continue ;; esac
    fi
    case $selected in
        create) create_lab ;;
        verify|verify-review) lookup_target; verify_lab ;;
        destroy|destroy-review) lookup_target; destroy_lab ;;
    esac
    [[ $action == menu ]] || break
done
