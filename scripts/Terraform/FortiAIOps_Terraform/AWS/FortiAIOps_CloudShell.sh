#!/usr/bin/env bash
# Run in AWS CloudShell. With no arguments the menu remains open after an action.
set -euo pipefail
umask 077
export AWS_PAGER="" AWS_CLI_AUTO_PROMPT=off

release_version=2026-12-04.2
template_name=FortiAIOps_CloudFormation.yaml
template_sha=a220745172c2a56231ed51f7c1b2b9a74b8146f4666fd0bf515eb8ae29c7c8d8
previous_template_sha=18245fe5bbdf7217b39a50e3304367e7be868065cc35f800086f3968b4efbe80
legacy_template_sha=af0159b1f34deba8849587fda659f2df38a123be5451e8c19204979dafaee328
marketplace_ami=/aws/service/marketplace/prod-acnx7tofs7mn6/latest
username=
region=${AWS_REGION:-${AWS_DEFAULT_REGION:-us-east-1}}
stack_name=fortiaiops-lab

fail() { printf '%s\n' "$*" >&2; exit 1; }

prompt() {
    local label=$1 default=${2:-} value
    if [[ -n $default ]]; then
        printf '%s [%s]: ' "$label" "$default" >&2
    else
        printf '%s: ' "$label" >&2
    fi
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
        input=$(prompt 'Your username (letters and numbers)' "$username")
    else
        input=$(prompt 'Username (press Enter to select an existing stack by name)')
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
    printf '\nAccount %s  |  Region %s  |  Stack %s\n' "$account" "$region" "$stack_name"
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
    local ami key cidr customize size vpc subnet private_ip parameters answer created
    get_template_file
    cidr=$(prompt 'Your browser public IPv4 (paste from Copy /32 in the guide)')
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
    printf 'Latest FortiAIOps BYOL Marketplace AMI in %s: %s\n' "$region" "$ami"
    key=$(prompt 'Existing regional EC2 key-pair name')
    [[ -n $key ]] || fail 'Supply an existing regional EC2 key-pair name.'
    size=t3.2xlarge; vpc=10.250.17.0/24; subnet=$vpc; private_ip=10.250.17.10
    printf 'Defaults: %s, VPC/subnet %s, private IP %s, 17/100 GiB gp3 disks.\n' "$size" "$vpc" "$private_ip"
    customize=$(prompt 'Customize lab defaults? (y/N)' N)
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
    parameters=$(jq -cn --arg FortiAIOpsAmi "$ami" --arg KeyPairName "$key" --arg ManagementCIDR "$cidr" \
        --arg NamePrefix "$username" --arg InstanceType "$size" --arg VpcCIDR "$vpc" --arg SubnetCIDR "$subnet" \
        --arg PrivateIP "$private_ip" '$ARGS.named | to_entries | map({ParameterKey:.key, ParameterValue:.value})')
    printf 'Create %s in %s/%s using %s, key %s, %s, management %s.\n' "$stack_name" "$account" "$region" "$ami" "$key" "$size" "$cidr"
    printf 'Prefix %s, VPC %s, subnet %s, private IP %s. The stack creates a named, scoped IAM helper role. AWS charges apply.\n' "$username" "$vpc" "$subnet" "$private_ip"
    answer=$(prompt 'Type CREATE to submit')
    if [[ $answer != CREATE ]]; then printf 'Create cancelled.\n'; return; fi
    created=$(aws_call cloudformation create-stack --stack-name "$stack_name" \
        --template-body "file://$work/template.yaml" --parameters "$parameters" --capabilities CAPABILITY_NAMED_IAM \
        --tags Key=Application,Value=FortiAIOps "Key=UserPrefix,Value=$username" "Key=Name,Value=${username}_FortiAIOps" --query StackId --output text)
    check_stack_id "$created"
    printf 'Submitted %s. Waiting for stack creation.\n' "$created"
    aws_call cloudformation wait stack-create-complete --stack-name "$created" ||
        fail 'Creation did not reach CREATE_COMPLETE during the wait. Review CloudFormation Events before retrying.'
    printf 'Stack creation complete. Choose Verify to see the console URL and EC2 health.\n'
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
    python3 - "$work/original.json" "$template_sha" "$previous_template_sha" "$legacy_template_sha" <<'PY'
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
    local instance state instance_check system_check
    identify_stack "$stack_ref"
    printf '%s\nCloudFormation status: %s\n' "$stack_id" "$status"
    jq -r '.Stacks[0].Outputs[]? | select(.OutputKey=="ApplianceURL" or .OutputKey=="PublicIP" or
        .OutputKey=="PrivateIP" or .OutputKey=="Username" or .OutputKey=="InitialLogin") |
        "\(.OutputKey): \(.OutputValue)"' "$work/stack.json"
    case "$status" in CREATE_COMPLETE|UPDATE_COMPLETE|UPDATE_ROLLBACK_COMPLETE) ;; *)
        fail 'Stack is not ready. Check the CloudFormation Events tab.' ;; esac
    instance=$(aws_call cloudformation describe-stack-resource --stack-name "$stack_id" --logical-resource-id Appliance \
        --query StackResourceDetail.PhysicalResourceId --output text)
    [[ $instance =~ ^i-([0-9a-f]{8}|[0-9a-f]{17})$ ]] || fail 'The appliance instance is not available yet.'
    aws_call ec2 describe-instance-status --instance-ids "$instance" --include-all-instances --output json > "$work/health.json"
    state=$(jq -r '.InstanceStatuses[0].InstanceState.Name // "pending"' "$work/health.json")
    instance_check=$(jq -r '.InstanceStatuses[0].InstanceStatus.Status // "initializing"' "$work/health.json")
    system_check=$(jq -r '.InstanceStatuses[0].SystemStatus.Status // "initializing"' "$work/health.json")
    printf 'EC2 state: %s  |  Instance check: %s  |  System check: %s\n' "$state" "$instance_check" "$system_check"
    if [[ $state != running || $instance_check != ok || $system_check != ok ]]; then
        fail 'EC2 checks are not healthy yet. Run Verify again after startup.'
    fi
    printf 'Open ApplianceURL from your permitted management network to verify the appliance login.\n'
}

deletable() {
    if [[ $status == *_IN_PROGRESS || $status == DELETE_COMPLETE || $status == REVIEW_IN_PROGRESS ]]; then
        fail "Stack is $status. Wait for the current operation before destroying it."
    fi
    jq -e '.Stacks[0].EnableTerminationProtection != true' "$work/stack.json" >/dev/null ||
        fail 'Termination protection is enabled. Destroy cancelled.'
}

destroy_lab() {
    local target answer
    identify_stack "$stack_ref"
    deletable
    target=$stack_id
    printf 'Stack %s (%s). Deletion terminates the appliance, deletes both disks and releases its Elastic IP.\n' "$target" "$status"
    answer=$(prompt "To confirm this exact stack, type DELETE $target")
    if [[ $answer != "DELETE $target" ]]; then printf 'Destroy cancelled.\n'; return; fi
    identify_stack "$target"
    deletable
    aws_call cloudformation delete-stack --stack-name "$target"
    printf 'Deletion requested. Waiting for CloudFormation.\n'
    aws_call cloudformation wait stack-delete-complete --stack-name "$target" ||
        fail 'Deletion did not complete during the wait. Review CloudFormation Events.'
    printf 'CloudFormation confirmed deletion of %s.\n' "$target"
}

[[ $# -le 1 ]] || fail 'Usage: bash FortiAIOps_CloudShell.sh [create|verify|destroy]'
action=${1:-menu}
case "$action" in menu|create|verify|destroy) ;; *) fail 'Choose create, verify or destroy.' ;; esac
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
while true; do
    selected=$action
    if [[ $action == menu ]]; then
        printf '\nFortiAIOps CloudFormation\n1) Create\n2) Verify\n3) Destroy\n0) Exit\n'
        choice=$(prompt 'Selection') || exit 0
        case "$choice" in
            1) selected=create ;; 2) selected=verify ;; 3) selected=destroy ;; 0) exit 0 ;;
            *) printf 'Choose 1, 2, 3 or 0.\n'; continue ;;
        esac
    fi
    choose_target
    case "$selected" in create) create_lab ;; verify) verify_lab ;; destroy) destroy_lab ;; esac
    [[ $action == menu ]] || break
done
