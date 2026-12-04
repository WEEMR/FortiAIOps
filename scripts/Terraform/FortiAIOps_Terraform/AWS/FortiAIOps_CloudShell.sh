#!/usr/bin/env bash
# Run in AWS CloudShell. With no arguments the menu remains open after an action.
set -euo pipefail
umask 077
export AWS_PAGER="" AWS_CLI_AUTO_PROMPT=off

release_version=2026-12-04.3
template_name=FortiAIOps_CloudFormation.yaml
template_sha=985597a289b0ec5b409bc7fe572bf04a6c2fb334cd75d3791de9f46411e1c4d5
reviewed_templates=(
    "$template_sha"
    a220745172c2a56231ed51f7c1b2b9a74b8146f4666fd0bf515eb8ae29c7c8d8
    18245fe5bbdf7217b39a50e3304367e7be868065cc35f800086f3968b4efbe80
    af0159b1f34deba8849587fda659f2df38a123be5451e8c19204979dafaee328
)
marketplace_ami=/aws/service/marketplace/prod-acnx7tofs7mn6/latest
username=
region=${AWS_REGION:-${AWS_DEFAULT_REGION:-us-east-1}}
stack_name=fortiaiops-lab

heading_color= prompt_color= confirm_color= success_color= error_color= reset=
if [[ -t 1 && -t 2 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
    heading_color=$'\033[1;36m'
    prompt_color=$'\033[36m'
    confirm_color=$'\033[1;33m'
    success_color=$'\033[1;32m'
    error_color=$'\033[1;31m'
    reset=$'\033[0m'
fi

heading() { printf '\n%s%s%s\n' "$heading_color" "$1" "$reset"; }
field()   { printf '  %-28s %s\n' "$1" "$2"; }
success() { printf '\n%s%s%s\n' "$success_color" "$1" "$reset"; }
fail()    { printf '\n%s%s%s\n' "$error_color" "$*" "$reset" >&2; exit 1; }

prompt() {
    local label=$1 default=${2:-} color=${3:-$prompt_color} value
    printf '%s%s%s' "$color" "$label" "$reset" >&2
    if [[ -n $default ]]; then printf ' [%s]' "$default" >&2; fi
    printf ': ' >&2
    IFS= read -r value || return 1
    printf '%s' "${value:-$default}"
}

aws_call() { aws --region "$region" "$@"; }

lookup_stack_id() {
    local name=$1 id error
    if id=$(aws_call cloudformation describe-stacks --stack-name "$name" --query 'Stacks[0].StackId' --output text 2>"$work/lookup-error"); then
        case "$id" in
            arn:aws*:cloudformation:"$region":"$account":stack/"$name"/?*) printf '%s' "$id" ;;
            *) fail "Unexpected stack identity for $name." ;;
        esac
    else
        error=$(<"$work/lookup-error")
        [[ $error == *"(ValidationError)"*"Stack with id $name does not exist"* ]] || fail "$error"
    fi
}

resolve_username_stack() {
    local current_id legacy_name legacy_id choice
    legacy_name="FortiAIOps-$(printf '%s' "$username" | LC_ALL=C tr 'A-Z' 'a-z')"
    current_id=$(lookup_stack_id "$stack_name")
    legacy_id=$(lookup_stack_id "$legacy_name")
    if [[ -n $current_id && -n $legacy_id ]]; then
        choice=$(prompt "Both $stack_name and $legacy_name exist. Enter the exact stack name")
        case "$choice" in
            "$stack_name") stack_ref=$current_id ;;
            "$legacy_name") stack_name=$legacy_name; stack_ref=$legacy_id ;;
            *) fail 'Selection did not match either stack.' ;;
        esac
    elif [[ -n $current_id ]]; then
        stack_ref=$current_id
    elif [[ -n $legacy_id ]]; then
        stack_name=$legacy_name
        stack_ref=$legacy_id
    else
        fail "No $stack_name or $legacy_name stack in $region. To use a custom stack name, press Enter at the username prompt."
    fi
}

choose_target() {
    local input
    if [[ $selected == create ]]; then region=us-east-1; fi
    region=$(prompt 'AWS region' "$region")
    [[ $region =~ ^[a-z]{2}(-[a-z0-9]+)+-[0-9]+$ ]] || fail 'Enter a valid AWS region.'
    if [[ $selected == create ]]; then
        input=$(prompt 'Username' "$username")
    else
        input=$(prompt 'Username (Enter for stack name)')
    fi
    if [[ -n $input || $selected == create ]]; then
        [[ $input =~ ^[[:space:]]*([A-Za-z][A-Za-z0-9]{0,23})[[:space:]]*$ ]] ||
            fail 'Username must start with a letter and contain up to 24 letters or numbers.'
        username=${BASH_REMATCH[1]}
        stack_name="${username}FortiAIOps"
    else
        stack_name=$(prompt 'Existing stack name' "$stack_name")
    fi
    [[ $stack_name =~ ^[a-zA-Z][a-zA-Z0-9-]{0,127}$ ]] || fail 'Enter a valid CloudFormation stack name.'
    account=$(aws_call sts get-caller-identity --query Account --output text)
    [[ $account =~ ^[0-9]{12}$ ]] || fail 'Could not establish the active AWS account.'
    stack_ref=$stack_name
    if [[ $selected != create && -n $input ]]; then resolve_username_stack; fi
}

get_template_file() {
    local adjacent release_root
    adjacent="$(dirname -- "$0")/$template_name"
    if [[ -f $adjacent ]]; then
        cp -- "$adjacent" "$work/template.yaml"
    else
        release_root="https://raw.githubusercontent.com/WEEMR/FortiAIOps/terraform-$release_version/scripts/Terraform/releases/$release_version"
        curl -q --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
            --connect-timeout 10 --max-time 60 --max-filesize 51200 --retry 2 \
            "$release_root/FortiAIOps_Terraform/AWS/$template_name" --output "$work/template.yaml"
    fi
    (cd "$work" && printf '%s  template.yaml\n' "$template_sha" | sha256sum -c - >/dev/null) ||
        fail 'The template checksum differs from the approved release. Create cancelled.'
}

create_lab() {
    local ami cidr customize size vpc subnet private_ip parameters answer created
    get_template_file
    cidr=$(prompt 'Public IPv4 (Copy /32 in the guide)')
    cidr=$(python3 - "$cidr" <<'PYTHON'
import ipaddress
import sys

try:
    address = ipaddress.IPv4Address(sys.argv[1].strip().removesuffix("/32"))
    if not address.is_global or address.is_multicast:
        raise ValueError
except ValueError:
    sys.exit("Enter your workstation or VPN's public IPv4 address, with or without /32.")
print(f"{address}/32")
PYTHON
    )
    ami=$(aws_call ssm get-parameter --name "$marketplace_ami" --query Parameter.Value --output text) ||
        fail "Cannot resolve the latest FortiAIOps Marketplace AMI in $region. Check ssm:GetParameter access and regional product availability."
    [[ $ami =~ ^ami-([0-9a-f]{8}|[0-9a-f]{17})$ ]] ||
        fail "AWS Marketplace returned no valid FortiAIOps AMI for $region."
    size=t3.2xlarge
    vpc=10.250.17.0/24
    subnet=$vpc
    private_ip=10.250.17.10
    customize=$(prompt 'Change instance or network settings? (y/N)' N)
    case "$customize" in
        y|Y|yes|Yes)
            size=$(prompt 'Instance type' "$size")
            vpc=$(prompt 'VPC CIDR' "$vpc")
            subnet=$(prompt 'Subnet CIDR' "$vpc")
            private_ip=$(prompt 'Private IPv4 address' "$private_ip") ;;
        N|n|no|No) ;;
        *) fail 'Enter y or N.' ;;
    esac
    python3 - "$vpc" "$subnet" "$private_ip" <<'PY'
import ipaddress
import sys

try:
    vpc, subnet = map(ipaddress.IPv4Network, sys.argv[1:3])
    ip = ipaddress.IPv4Address(sys.argv[3])
    if not (16 <= vpc.prefixlen <= subnet.prefixlen <= 28 and subnet.subnet_of(vpc)):
        raise ValueError("the subnet must fit inside a /16 to /28 VPC")
    if ip not in subnet or int(ip) - int(subnet.network_address) < 4 or ip == subnet.broadcast_address:
        raise ValueError("select an assignable IPv4 address in the subnet")
except ValueError as error:
    sys.exit("Invalid network input: " + str(error))
PY
    parameters=$(jq -cn --arg FortiAIOpsAmi "$ami" --arg ManagementCIDR "$cidr" \
        --arg NamePrefix "$username" --arg InstanceType "$size" --arg VpcCIDR "$vpc" --arg SubnetCIDR "$subnet" \
        --arg PrivateIP "$private_ip" '$ARGS.named | to_entries | map({ParameterKey:.key, ParameterValue:.value})')
    heading 'Review stack'
    field 'Stack' "$stack_name"
    field 'Account / region' "$account / $region"
    field 'Instance / AMI' "$size / $ami"
    field 'SSH key to create' "${username}_FortiAIOps_Key"
    field 'OS / data disks' '17 GiB / 100 GiB (gp3)'
    field 'Management access' "$cidr"
    field 'VPC / subnet' "$vpc / $subnet"
    field 'Private IP' "$private_ip"

    printf '\nThe stack creates a named IAM role. AWS charges apply.\n'
    answer=$(prompt 'Type CREATE to deploy' '' "$confirm_color")
    if [[ $answer != CREATE ]]; then
        printf 'Create cancelled.\n'
        return
    fi
    created=$(aws_call cloudformation create-stack --stack-name "$stack_name" \
        --template-body "file://$work/template.yaml" --parameters "$parameters" --capabilities CAPABILITY_NAMED_IAM \
        --tags Key=Application,Value=FortiAIOps "Key=UserPrefix,Value=$username" "Key=Name,Value=${username}_FortiAIOps" --query StackId --output text)
    check_stack_id "$created"
    printf '\nCreating %s ...\n' "$stack_name"
    aws_call cloudformation wait stack-create-complete --stack-name "$created" ||
        fail 'Creation did not reach CREATE_COMPLETE during the wait. Review CloudFormation Events before retrying.'
    success "$stack_name created. Select 2 to verify."
}

check_stack_id() {
    case "$1" in
        arn:aws*:cloudformation:"$region":"$account":stack/"$stack_name"/?*) ;;
        *) fail 'The stack ID does not match the selected account, region and stack name.' ;;
    esac
}

identify_stack() {
    # Pin subsequent requests to the unique ARN, including after a human confirmation.
    local requested=$1
    aws_call cloudformation describe-stacks --stack-name "$requested" --output json > "$work/stack.json"
    stack_id=$(jq -er --arg name "$stack_name" '.Stacks | select(length==1) | .[0] |
        select(.StackName==$name and .ParentId==null) | .StackId | strings' "$work/stack.json") ||
        fail 'Choose a top-level stack in this account and region.'
    check_stack_id "$stack_id"
    [[ $requested == "$stack_name" || $requested == "$stack_id" ]] || fail 'Stack identity changed.'
    aws_call cloudformation get-template --stack-name "$stack_id" --template-stage Original --output json > "$work/original.json"
    python3 - "$work/original.json" "${reviewed_templates[@]}" <<'PY'
import hashlib
import json
import sys

with open(sys.argv[1], encoding="utf-8") as source:
    body = json.load(source).get("TemplateBody")
if not isinstance(body, str):
    sys.exit("Cannot identify this stack as the reviewed FortiAIOps template.")
body = body.replace("\r\n", "\n").removesuffix("\n") + "\n"
if hashlib.sha256(body.encode()).hexdigest() not in sys.argv[2:]:
    sys.exit("This stack does not use the reviewed FortiAIOps template.")
PY
    status=$(jq -er '.Stacks[0].StackStatus' "$work/stack.json")
}

verify_lab() {
    local instance state instance_check system_check label value
    identify_stack "$stack_ref"
    heading 'Stack'
    field 'Name' "$stack_name"
    field 'Account / region' "$account / $region"
    field 'CloudFormation status' "$status"
    case "$status" in
        CREATE_COMPLETE|UPDATE_COMPLETE|UPDATE_ROLLBACK_COMPLETE) ;;
        *) fail 'Stack is not ready. Check CloudFormation Events.' ;;
    esac

    instance=$(aws_call cloudformation describe-stack-resource --stack-name "$stack_id" --logical-resource-id Appliance \
        --query StackResourceDetail.PhysicalResourceId --output text)
    [[ $instance =~ ^i-([0-9a-f]{8}|[0-9a-f]{17})$ ]] || fail 'The appliance instance is not available yet.'
    heading 'Appliance access'
    jq -r '(.Stacks[0].Outputs // [] | map({key:.OutputKey, value:.OutputValue}) | from_entries) as $o |
        [["Console URL", $o.ApplianceURL], ["Public IP", $o.PublicIP], ["Private IP", $o.PrivateIP],
         ["Username", $o.Username]][] | select(.[1] != null) | @tsv' "$work/stack.json" |
    while IFS=$'\t' read -r label value; do
        field "$label" "$value"
    done
    field 'Physical ID (EC2 instance ID)' "$instance"
    printf '\nFortiAIOps 3.x: use the Physical ID as the first password, then change it.\n'

    heading 'EC2 health'
    aws_call ec2 describe-instance-status --instance-ids "$instance" --include-all-instances --output json > "$work/health.json"
    state=$(jq -r '.InstanceStatuses[0].InstanceState.Name // "pending"' "$work/health.json")
    instance_check=$(jq -r '.InstanceStatuses[0].InstanceStatus.Status // "initializing"' "$work/health.json")
    system_check=$(jq -r '.InstanceStatuses[0].SystemStatus.Status // "initializing"' "$work/health.json")
    field 'EC2 state' "$state"
    field 'Instance check' "$instance_check"
    field 'System check' "$system_check"

    if [[ $state != running || $instance_check != ok || $system_check != ok ]]; then
        fail 'EC2 checks are pending or impaired. Run Verify again after startup.'
    fi
    success 'EC2 checks passed.'
}

deletable() {
    if [[ $status == *_IN_PROGRESS || $status == DELETE_COMPLETE || $status == REVIEW_IN_PROGRESS ]]; then
        fail "Stack is $status. Wait for the current operation before destroying it."
    fi
    jq -e '.Stacks[0].EnableTerminationProtection != true' "$work/stack.json" >/dev/null ||
        fail 'Termination protection is enabled. Destroy cancelled.'
}

destroy_lab() {
    local target answer key
    identify_stack "$stack_ref"
    deletable
    target=$stack_id
    heading 'Stack to delete'
    field 'Name' "$stack_name"
    field 'Account / region' "$account / $region"
    field 'Status' "$status"
    key=$(jq -r '.Stacks[0].Outputs[]? | select(.OutputKey == "KeyPairName") | .OutputValue' "$work/stack.json")
    if [[ -n $key ]]; then field 'SSH key to delete' "$key"; fi
    printf '\nThis deletes the appliance and both disks and releases the Elastic IP.\n'
    printf 'To confirm, enter the following line:\n\nDELETE %s\n\n' "$target"
    answer=$(prompt 'Confirmation' '' "$confirm_color")
    if [[ $answer != "DELETE $target" ]]; then
        printf 'Destroy cancelled.\n'
        return
    fi
    identify_stack "$target"
    deletable
    aws_call cloudformation delete-stack --stack-name "$target"
    printf '\nDeleting %s ...\n' "$stack_name"
    aws_call cloudformation wait stack-delete-complete --stack-name "$target" ||
        fail 'Deletion did not complete during the wait. Review CloudFormation Events.'
    success "$stack_name deleted."
}

[[ $# -le 1 ]] || fail 'Usage: bash FortiAIOps_CloudShell.sh [create|verify|destroy]'
action=${1:-menu}
case "$action" in menu|create|verify|destroy) ;; *) fail 'Choose create, verify or destroy.' ;; esac
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
while true; do
    selected=$action
    if [[ $action == menu ]]; then
        heading 'FortiAIOps CloudFormation'
        printf '\n  1) Create\n  2) Verify\n  3) Destroy\n\n  0) Exit\n\n'
        choice=$(prompt 'Selection') || exit 0
        case "$choice" in
            1) selected=create ;; 2) selected=verify ;; 3) selected=destroy ;; 0) exit 0 ;;
            *) printf 'Choose 1, 2, 3 or 0.\n'; continue ;;
        esac
    fi
    case "$selected" in
        create) heading 'Create lab' ;;
        verify) heading 'Verify lab' ;;
        destroy) heading 'Destroy lab' ;;
    esac
    choose_target
    case "$selected" in
        create) create_lab ;;
        verify) verify_lab ;;
        destroy) destroy_lab ;;
    esac
    [[ $action == menu ]] || break
done
