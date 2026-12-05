#!/usr/bin/env bash
# Run in AWS CloudShell. With no arguments the menu remains open after an action.
set -euo pipefail
umask 077
export AWS_PAGER="" AWS_CLI_AUTO_PROMPT=off

release_version=2026-12-05.6
template_name=FortiAIOps_CloudFormation.yaml
template_sha=779b5289abc5ffda6ff49f8009fe11c1fd8be3ad951fd485f3137a802d9e9ef6
reviewed_templates=(
    "$template_sha"
    137b8897c645a6ae8ec75ae5aad4c6aec04d1a5c7adb5d0c8cb1442fd468e5aa
    985597a289b0ec5b409bc7fe572bf04a6c2fb334cd75d3791de9f46411e1c4d5
    a220745172c2a56231ed51f7c1b2b9a74b8146f4666fd0bf515eb8ae29c7c8d8
    18245fe5bbdf7217b39a50e3304367e7be868065cc35f800086f3968b4efbe80
    af0159b1f34deba8849587fda659f2df38a123be5451e8c19204979dafaee328
)
marketplace_ami=/aws/service/marketplace/prod-acnx7tofs7mn6/latest
username=
guide_username=
guide_public_cidr=
guide_region=
region=${AWS_REGION:-${AWS_DEFAULT_REGION:-us-east-1}}
stack_name=fortiaiops-lab
boot_estimate=900
health_timeout=600
health_interval=15

value_color= heading_color= prompt_color= quiet_color= confirm_color= password_color= success_color= error_color= reset=
if [[ -t 1 && -t 2 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
    heading_color=$'\033[1;36m'
    prompt_color=$'\033[36m'
    value_color=$'\033[1;33m'
    confirm_color=$'\033[33m'
    password_color=$'\033[1;32m'
    success_color=$'\033[32m'
    error_color=$'\033[31m'
    reset=$'\033[0m'
    case "$TERM" in
        *256color*|*direct*)
            heading_color=$'\033[1;38;5;110m'
            prompt_color=$'\033[38;5;110m'
            value_color=$'\033[1;38;5;215m'
            quiet_color=$'\033[38;5;245m'
            confirm_color=$'\033[38;5;179m'
            password_color=$'\033[1;38;5;114m'
            success_color=$'\033[38;5;108m'
            error_color=$'\033[38;5;167m' ;;
    esac
fi

heading() { printf '\n%s%s%s\n' "$heading_color" "$1" "$reset"; }
field()   { printf '  %-29s %s%s%s\n' "$1" "${3:-}" "$2" "${3:+$reset}"; }
option()  { printf '  %s%s)%s %s\n' "$prompt_color" "$1" "$reset" "$2"; }
note()    { printf '  %s%s%s\n' "$quiet_color" "$1" "$reset"; }
success() { printf '\n%s%s%s\n' "$success_color" "$1" "$reset"; }
fail()    { printf '\n%s%s%s\n' "$error_color" "$*" "$reset" >&2; exit 1; }

# Format display text only. Keep the original spelling returned by CloudFormation.
display_target() (
    local name=$1 owner=$target_owner resume=$reset${2:-}
    if [[ -n $value_color && -n $owner ]]; then
        shopt -s nocasematch
        case "$name" in
            "${owner}FortiAIOps"|"${owner}_FortiAIOps_Key"|"${owner}_FortiAIOps_HelperRole_${region//-/_}")
                printf '%s%s%s%s' "$value_color" "${name:0:${#owner}}" "$resume" "${name:${#owner}}"
                return ;;
            "FortiAIOps-${owner}")
                local prefix_length=$((${#name} - ${#owner}))
                printf '%s%s%s%s' "${name:0:prefix_length}" "$value_color" "${name:prefix_length}" "$resume"
                return ;;
        esac
    fi
    printf '%s' "$name"
)

prompt() {
    local label=$1 default=${2:-} color=${3:-$prompt_color} value
    printf '  %s%s%s' "$color" "$label" "$reset" >&2
    if [[ -n $default ]]; then printf ' [%s%s%s]' "${4:-}" "$default" "${4:+$reset}" >&2; fi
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
    local legacy_name name id choice i count=0
    local names=() ids=()
    legacy_name="FortiAIOps-$(printf '%s' "$username" | LC_ALL=C tr 'A-Z' 'a-z')"
    if aws_call cloudformation list-stacks --output json >"$work/stacks.json" 2>"$work/list-error"; then
        jq -r --arg current "$stack_name" --arg legacy "$legacy_name" '
            [.StackSummaries[] | select(.ParentId == null and .StackStatus != "DELETE_COMPLETE")
             | (.StackName | ascii_downcase) as $name
             | select($name == ($current | ascii_downcase) or $name == ($legacy | ascii_downcase))]
            | unique_by(.StackId) | sort_by((.StackName | ascii_downcase) != ($current | ascii_downcase), .StackName)
            | .[] | [.StackName, .StackId] | @tsv' "$work/stacks.json" >"$work/matches"
    elif [[ $(<"$work/list-error") == *AccessDenied* ]]; then
        note 'Case-insensitive lookup needs cloudformation:ListStacks. Checking exact names.'
        : >"$work/matches"
        for name in "$stack_name" "$legacy_name"; do
            id=$(lookup_stack_id "$name")
            if [[ -n $id ]]; then printf '%s\t%s\n' "$name" "$id" >>"$work/matches"; fi
        done
    else
        fail "$(<"$work/list-error")"
    fi

    while IFS=$'\t' read -r name id; do
        check_stack_id "$id" "$name"
        names[count]=$name
        ids[count]=$id
        count=$((count + 1))
    done <"$work/matches"
    (( count > 0 )) || fail "No FortiAIOps stack for $username in account $account, region $region."
    if (( count == 1 )); then
        stack_name=${names[0]}
        stack_ref=${ids[0]}
        return
    fi

    heading 'Select a stack'
    for ((i=0; i<count; i++)); do option "$((i + 1))" "$(display_target "${names[i]}")"; done
    choice=$(prompt 'Stack choice')
    for ((i=0; i<count; i++)); do
        if [[ $choice == "$((i + 1))" || $choice == "${names[i]}" ]]; then
            stack_name=${names[i]}
            stack_ref=${ids[i]}
            return
        fi
    done
    fail 'Selection did not match a listed stack.'
}

# Set choice in the caller. Keep the line-oriented form for pipes and basic terminals.
list_choice() {
    local label=$1 color=$2 item
    shift 2
    if [[ -t 0 && -t 2 && ${TERM:-dumb} != dumb ]]; then
        choice=$(python3 "$work/fortiaiops_ui.py" vertical-menu "$label" 1 "$color" "$reset" "$@")
    else
        printf '\n'
        for item in "$@"; do option "${item%%)*}" "${item#*) }"; done
        printf '\n'
        choice=$(prompt "$label" 1 "$color")
    fi
}

choose_create_settings() {
    local choice
    region=us-east-1
    create_cidr=$guide_public_cidr
    if [[ -n $username && -n $create_cidr ]]; then
        field 'AWS region' "$region"
        field 'Username' "$username" "$value_color"
        field 'Public IPv4' "$create_cidr" "$value_color"
        while true; do
            list_choice 'Use these settings' "$prompt_color" '1) Continue' '2) Edit settings' || fail 'Create cancelled.'
            case "$choice" in
                1) return ;;
                2) break ;;
                *) note 'Choose 1 or 2.' ;;
            esac
        done
    fi
    region=$(prompt 'AWS region' "$region")
    username=$(prompt 'Username' "$username" "$prompt_color" "$value_color")
    create_cidr=$(prompt 'Public IPv4' "$create_cidr" "$prompt_color" "$value_color")
    create_cidr=$(management_cidr "$create_cidr")
}

choose_target() {
    local input
    target_owner=
    if [[ $selected == create ]]; then
        choose_create_settings
        input=$username
    elif [[ -n $guide_region ]]; then
        region=$guide_region
        input=$guide_username
    else
        region=$(prompt 'AWS region' "$region")
        if [[ -n $guide_username ]]; then
            input=$(prompt 'Username (/stack for existing stack name)' "$username" "$prompt_color" "$value_color")
            if [[ $input == /stack ]]; then input=; fi
        else
            input=$(prompt 'Username (Enter for stack name)')
        fi
    fi
    [[ $region =~ ^[a-z]{2}(-[a-z0-9]+)+-[0-9]+$ ]] || fail 'Enter a valid AWS region.'
    if [[ -n $input || $selected == create ]]; then
        [[ $input =~ ^[[:space:]]*([A-Za-z][A-Za-z0-9]{0,23})[[:space:]]*$ ]] ||
            fail 'Username must start with a letter and contain up to 24 letters or numbers.'
        username=${BASH_REMATCH[1]}
        target_owner=$username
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

management_cidr() {
    python3 - "$1" <<'PY'
import ipaddress
import sys

try:
    address = ipaddress.IPv4Address(sys.argv[1].strip().removesuffix("/32"))
    if not address.is_global or address.is_multicast:
        raise ValueError
except ValueError:
    sys.exit("Enter your workstation or VPN's public IPv4 address, with or without /32.")
print(f"{address}/32")
PY
}

valid_network() {
    python3 - "$1" "$2" "$3" <<'PY'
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
}

review_menu() {
    local label=$1 default=$2 i=0 item
    shift 2
    if [[ ! -t 0 || ! -t 2 || ${TERM:-dumb} == dumb ]]; then
        printf '\n' >&2
        for item in "$@"; do
            i=$((i + 1))
            printf '  %d) %s' "$i" "$item" >&2
        done
        printf '\n\n' >&2
        prompt "$label" "$default"
        return
    fi

    local items=()
    for item in "$@"; do
        i=$((i + 1))
        items+=("$i) $item")
    done
    python3 "$work/fortiaiops_ui.py" menu "$label" "$default" "$prompt_color" "$reset" "${items[@]}"
}

show_stack_review() {
    python3 - "$stack_name" "$account" "$region" "$size" "$ami" "$data_gib" "$username" \
        "$cidr" "$vpc" "$subnet" "$private_ip" "$hourly" "$daily" "$heading_color" "$value_color" "$reset" <<'PY'
import re
import shutil
import sys

(stack, account, region, size, ami, disk, user, cidr, vpc, subnet, ip, hourly,
 daily, title_color, accent, reset) = sys.argv[1:]
utf = "utf" in sys.stdout.encoding.lower()
def title(text):
    return title_color + text + reset

def named(text):
    return accent + user + reset + text[len(user):]

def field(label, value, width=11):
    return f"{label:<{width}}  {value}"

left = [
    title("Review stack"), field("Stack", named(stack)), field("Account", account), field("Region", region),
    "", field("Instance", size), field("AMI", ami), field("OS / data", f"17 / {disk} GiB (gp3)"),
    "", field("SSH key", named(f"{user}_FortiAIOps_Key")),
    field("IAM role", named(f"{user}_FortiAIOps_HelperRole_{region.replace('-', '_')}")),
]
right = [
    title("Network"), field("Management IPv4", accent + cidr + reset, 15),
    field("VPC", vpc, 15), field("Subnet", subnet, 15), field("Private IP", ip, 15), "",
    title("Estimated cost · N. Virginia" if utf else "Estimated cost (N. Virginia)"),
    field("Per hour", hourly, 15), field("Per day", daily, 15), "", "EC2, gp3 storage and one public IPv4.",
]
if region != "us-east-1":
    right.append(f"Rates in {region} may differ.")

def cells(text):
    return len(re.sub(r"\033\[[0-9;]*m", "", text))

width = shutil.get_terminal_size((80, 24)).columns
left_width = max(map(cells, left))
print()
if sys.stdout.isatty() and width >= 2 + left_width + 5 + max(map(cells, right)) + 1:
    for i in range(max(len(left), len(right))):
        a = left[i] if i < len(left) else ""
        b = right[i] if i < len(right) else ""
        divider = "┊" if utf else ":"
        print(f"  {a}{' ' * (left_width - cells(a))}  {divider}  {b}".rstrip())
else:
    for row in left + [""] + right:
        print("  " + row if row else "")
PY
}

edit_review_network() {
    local next_vpc next_subnet next_ip next_public next_cidr subnet_default=$subnet
    heading 'Network settings'
    next_vpc=$(prompt 'VPC CIDR' "$vpc") || return 1
    if [[ $subnet == "$vpc" ]]; then subnet_default=$next_vpc; fi
    next_subnet=$(prompt 'Subnet CIDR' "$subnet_default") || return 1
    next_ip=$(prompt 'Private IPv4 address' "$private_ip") || return 1
    next_public=$(prompt 'Management IPv4' "$cidr" "$prompt_color" "$value_color") || return 1
    if next_cidr=$(management_cidr "$next_public") && valid_network "$next_vpc" "$next_subnet" "$next_ip"; then
        vpc=$next_vpc
        subnet=$next_subnet
        private_ip=$next_ip
        cidr=$next_cidr
    else
        printf 'Network changes discarded. Select Network settings to edit again.\n' >&2
    fi
    return 0
}

deployment_details() {
    local action disk_choice disk_default
    while true; do
        heading 'Deployment details'
        field 'Instance / AMI' "$size / $ami"
        field 'OS / data disks' "17 / $data_gib GiB (gp3)"
        field 'On stack deletion' 'Both disks are deleted; the Elastic IP is released.'
        heading 'Access'
        field 'SSH / HTTPS' "TCP 22, 443 from $cidr"
        field 'Syslog / telemetry' 'UDP 514, 4013 from all IPv4 sources'
        field 'SSH key' "$(display_target "${username}_FortiAIOps_Key")"
        heading 'CloudFormation helper'
        field 'Lambda' "${username}_FortiAIOps_Helper"
        field 'IAM role' "$(display_target "${username}_FortiAIOps_HelperRole_${region//-/_}")"
        note 'Checks the AMI, configures VPC defaults and tags lab resources.'
        action=$(review_menu 'Details choice' 1 'Back to review' 'Network settings' 'Data disk size') || return 1
        case "$action" in
            1) return 0 ;;
            2) edit_review_network || return 1
               return 0 ;;
            3) disk_default=1
               [[ $data_gib != 500 ]] || disk_default=2
               disk_choice=$(review_menu 'Data disk' "$disk_default" '100 GiB' '500 GiB' 'Back') || return 1
               case "$disk_choice" in
                   1) data_gib=100; return 0 ;;
                   2) data_gib=500; return 0 ;;
                   3) ;;
                   *) note 'Choose 1, 2, or 3.' ;;
               esac ;;
            *) note 'Choose 1, 2, or 3.' ;;
        esac
    done
}

create_lab() {
    local ami cidr size vpc subnet private_ip parameters choice created hourly daily
    local data_gib=100
    get_template_file
    cidr=$create_cidr
    ami=$(aws_call ssm get-parameter --name "$marketplace_ami" --query Parameter.Value --output text) ||
        fail "Cannot resolve the latest FortiAIOps Marketplace AMI in $region. Check ssm:GetParameter access and regional product availability."
    [[ $ami =~ ^ami-([0-9a-f]{8}|[0-9a-f]{17})$ ]] ||
        fail "AWS Marketplace returned no valid FortiAIOps AMI for $region."
    size=t3.2xlarge
    vpc=10.250.17.0/24
    subnet=$vpc
    private_ip=10.250.17.10
    while true; do
        # N. Virginia On-Demand compute, one IPv4 and gp3 storage over a 730-hour month.
        read -r hourly daily < <(LC_ALL=C awk -v data="$data_gib" 'BEGIN {
            rate = 0.3328 + 0.005 + (17 + data) * 0.08 / 730
            printf "$%.2f $%.2f\n", rate, rate * 24
        }')
        show_stack_review
        choice=$(review_menu 'Review choice' 1 'Create' 'Cancel' 'Network settings' 'Deployment details') || choice=2
        case "$choice" in
            1) break ;;
            2) printf 'Create cancelled.\n'; return ;;
            3) edit_review_network || { printf 'Create cancelled.\n'; return; } ;;
            4) deployment_details || { printf 'Create cancelled.\n'; return; } ;;
            *) note 'Choose 1, 2, 3, or 4.' ;;
        esac
    done

    parameters=$(jq -cn --arg FortiAIOpsAmi "$ami" --arg ManagementCIDR "$cidr" \
        --arg NamePrefix "$username" --arg InstanceType "$size" --arg DataDiskGiB "$data_gib" --arg VpcCIDR "$vpc" --arg SubnetCIDR "$subnet" \
        --arg PrivateIP "$private_ip" '$ARGS.named | to_entries | map({ParameterKey:.key, ParameterValue:.value})')
    local token
    token=$(python3 -c 'import uuid; print(uuid.uuid4())')
    created=$(aws_call cloudformation create-stack --stack-name "$stack_name" \
        --client-request-token "$token" --template-body "file://$work/template.yaml" --parameters "$parameters" --capabilities CAPABILITY_NAMED_IAM \
        --tags Key=Application,Value=FortiAIOps "Key=UserPrefix,Value=$username" "Key=Name,Value=${username}_FortiAIOps" --query StackId --output text)
    check_stack_id "$created"
    printf '\nCreating %s ...\n' "$(display_target "$stack_name")"
    local wait_status
    monitor_progress create "$region" "$created" "$work/template.yaml" "$token" || {
        wait_status=$?
        if (( wait_status == 130 )); then
            note 'Stopped monitoring. Check the stack in CloudFormation.'
            exit 130
        fi
        fail 'Creation did not reach CREATE_COMPLETE during the wait. Review CloudFormation Events before retrying.'
    }
    success "$(display_target "$stack_name" "$success_color") created."
    show_boot_estimate
}

show_boot_estimate() {
    heading 'Appliance startup'
    printf '  %s\n' 'The VM is running. FortiAIOps prepares its data disk, loads the Docker image,' \
        'and starts the application container. Allow about 15 minutes for startup.'
    printf '\n  %sGet your FortiAIOps license ready.%s\n' "$value_color" "$reset"
    printf '  %s\n' 'Apply it once the web console is available.'
    [[ -t 0 && -t 1 ]] || return 0
    printf '\n  %s\n' 'Press Enter to skip the timer. Choose 2 · Verify for the console URL.'
    python3 "$work/fortiaiops_ui.py" startup "$boot_estimate"
}

monitor_progress() {
    ui_python '
import asyncio
from contextlib import contextmanager
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

import fortiaiops_ui as ui

interactive = sys.stdout.isatty()
term = os.environ.get("TERM", "dumb")

async def sample(command, field):
    proc = await asyncio.create_subprocess_exec(*command, stdin=subprocess.DEVNULL,
                                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    try:
        output, _ = await asyncio.wait_for(proc.communicate(), timeout=6)
        if proc.returncode:
            return None
        rows = json.loads(output)[field]
        return rows if isinstance(rows, list) and all(isinstance(row, dict) for row in rows) else None
    except (asyncio.TimeoutError, KeyError, TypeError, ValueError):
        return None
    finally:
        if proc.returncode is None:
            proc.kill()
            await proc.communicate()


class StackDisplay:
    def __init__(self, expected, creating):
        labels = {
            "Network": "VPC Gateway AttachGateway VpcDefaults Subnet InternetRoute SubnetRouteTable ApplianceGroup ManagementInterface",
            "Appliance": "ApplianceKey Appliance DiskNames",
            "Public IP": "ElasticAddress AssociateAddress",
            "Helpers": "HelperRole Helper HelperWrites MetadataLookup",
        }
        self.groups = {label: expected.intersection(names.split()) for label, names in labels.items()}
        self.groups["Other"] = expected.difference(*self.groups.values())
        self.total = len(expected)
        self.done_status = "CREATE_COMPLETE" if creating else "DELETE_COMPLETE"
        self.active_status = "CREATE_IN_PROGRESS" if creating else "DELETE_IN_PROGRESS"
        self.states = {}
        self.done = set()
        self.available = False
        self.board = False
        self.toggle = False
        self.start = time.monotonic()
        self.frame = ui.Frame()
        self.last = None
        self.cursor = interactive and term != "dumb"

    def observe(self, resource, status):
        self.states[resource] = status
        if status == self.done_status:
            self.done.add(resource)

    def board_lines(self):
        if not self.total:
            return ["Resource inventory unavailable"]
        lines = ["Group       Done   Activity"]
        for label, members in self.groups.items():
            if not members:
                continue
            completed = len(self.done & members)
            counts = f"{completed}/{len(members)}" if self.available else "-"
            active = sorted(r for r in members - self.done if self.states.get(r) == self.active_status)
            failed = sorted(r for r in members if self.states.get(r, "").endswith("_FAILED"))
            if not self.available:
                activity = "Unavailable"
            elif failed:
                activity = "Failed: " + failed[0]
            elif active:
                activity = active[0] + (f" +{len(active) - 1}" if len(active) > 1 else "")
            elif completed == len(members):
                activity = "Done"
            else:
                activity = "Waiting"
            lines.append(f"{label:<11} {counts:<6} {activity}")
        return lines

    def render(self, result=None):
        elapsed = time.monotonic() - self.start
        duration = ui.clock(elapsed) + " elapsed"
        if result == 0:
            value = "100%  Stack complete" if self.done_status == "CREATE_COMPLETE" else "100%  Stack deleted"
            fraction = 1
        elif result is not None:
            value, fraction = "Stack wait stopped", None
        elif not self.available or not self.total:
            value, fraction = "Waiting for resource status", None
        else:
            count = len(self.done)
            fraction = count / self.total
            value = f"{count}/{self.total}  Finalizing" if count == self.total else f"{count}/{self.total} resources"
        if not interactive:
            if value != self.last:
                print(f"  CloudFormation  {value}  {duration}", flush=True)
            self.last = value
            return
        width = ui.columns()
        line = ui.progress_line("CloudFormation", fraction, value, duration, value + "  " + duration, elapsed, width)
        if not self.cursor:
            print("\r" + line.ljust(width), end="", flush=True)
            return
        lines = [line]
        if self.toggle and result is None:
            lines.append(ui.board_hint(self.board, width))
            if self.board:
                lines.extend(row[:width] for row in self.board_lines())
        lines = lines[:max(1, shutil.get_terminal_size((80, 24)).lines - 1)]
        self.frame.paint(lines)

    async def animate(self):
        while True:
            self.render()
            await asyncio.sleep(0.5)

    @contextmanager
    def keyboard(self):
        if not (self.cursor and sys.stdin.isatty()):
            yield
            return
        fd = sys.stdin.fileno()
        loop = asyncio.get_running_loop()

        def on_key():
            keys = os.read(fd, 128)
            if not keys:
                loop.remove_reader(fd)
                self.toggle = False
            else:
                self.board = ui.board_key(self.board, keys)
            self.render()

        with ui.single_key_mode(fd):
            loop.add_reader(fd, on_key)
            try:
                self.toggle = True
                yield
            finally:
                loop.remove_reader(fd)


async def stack(action, region, stack_id, inventory, token):
    creating = action == "create"
    with open(inventory, encoding="utf-8") as stream:
        if creating:
            resources = stream.read().split("\nResources:\n", 1)[1].split("\nOutputs:", 1)[0]
            expected = set(re.findall(r"^  ([A-Za-z0-9]+):$", resources, re.MULTILINE))
        else:
            expected = {row["LogicalResourceId"] for row in json.load(stream)
                        if row.get("LogicalResourceId") and row.get("ResourceStatus") != "DELETE_COMPLETE"}
    aws = ["aws", "--region", region, "cloudformation"]
    target = ["--stack-name", stack_id]
    resources_cmd = aws + ["list-stack-resources"] + target + ["--output", "json"]
    events_cmd = aws + ["describe-stack-events"] + target + ["--no-paginate", "--output", "json"]
    view = StackDisplay(expected, creating)
    seen = set()
    with tempfile.TemporaryFile(mode="w+", errors="replace") as errors:
        waiter = await asyncio.create_subprocess_exec(*aws, "wait", f"stack-{action}-complete", *target,
                                                     stdin=subprocess.DEVNULL, stderr=errors)
        finished = asyncio.create_task(waiter.wait())
        animation = None
        try:
            with view.keyboard():
                if interactive:
                    animation = asyncio.create_task(view.animate())
                while True:
                    result = waiter.returncode
                    events = await sample(events_cmd, "StackEvents")
                    matching = False
                    for event in reversed(events or []):
                        resource, status = event.get("LogicalResourceId", ""), event.get("ResourceStatus", "")
                        ident = event.get("EventId")
                        if (event.get("StackId") != stack_id or event.get("ClientRequestToken") != token
                                or not ident or not re.fullmatch("[A-Za-z0-9]+", resource)
                                or not re.fullmatch("[A-Z_]+", status)):
                            continue
                        matching = matching or resource in expected
                        if ident in seen:
                            continue
                        seen.add(ident)
                        if resource in expected:
                            view.observe(resource, status)
                        if not interactive:
                            print(f"  {resource}  {status}", flush=True)
                    if result is not None:
                        view.render(result)
                        break
                    rows = await sample(resources_cmd, "StackResourceSummaries")
                    for row in rows or []:
                        resource, status = row.get("LogicalResourceId"), row.get("ResourceStatus")
                        if resource in expected and isinstance(status, str) and status.startswith(action.upper() + "_"):
                            view.observe(resource, status)
                    view.available = rows is not None or matching
                    view.render()
                    await asyncio.wait([finished], timeout=8)
        finally:
            if animation:
                animation.cancel()
                await asyncio.gather(animation, return_exceptions=True)
            if waiter.returncode is None:
                waiter.terminate()
                try:
                    await asyncio.wait_for(asyncio.shield(finished), timeout=2)
                except asyncio.TimeoutError:
                    waiter.kill()
            await finished
            if interactive:
                print()
            errors.seek(0)
            sys.stderr.write(errors.read())
    return 130 if result in (-2, 130) else int(result != 0)

try:
    def stop_monitor(signum, _frame):
        raise SystemExit(128 + signum)

    for sig in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, stop_monitor)
    sys.exit(asyncio.run(stack(*sys.argv[1:])))
except KeyboardInterrupt:
    sys.exit(130)
' "$@"
}

check_stack_id() {
    local expected_name=${2:-$stack_name}
    case "$1" in
        arn:aws*:cloudformation:"$region":"$account":stack/"$expected_name"/?*) ;;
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
    if [[ -n $value_color && -z $target_owner ]]; then
        target_owner=$(jq -r '.Stacks[0].Parameters[]? | select(.ParameterKey=="NamePrefix") | .ParameterValue' "$work/stack.json")
    fi
}

verify_lab() {
    local instance label value
    identify_stack "$stack_ref"
    heading 'Stack'
    field 'Name' "$(display_target "$stack_name")"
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
    printf '  %s%-29s %s%s\n' "$password_color" 'Password' "$instance" "$reset"
    printf '\n'
    printf '  %s\n' 'For FortiAIOps 3.x, the EC2 instance ID is your initial password. Change it at first login.'

    heading 'EC2 health'
    wait_for_ec2_health "$instance"
}

wait_for_ec2_health() {
    local instance=$1 start=$SECONDS remaining elapsed delay next_poll sample last_sample= state instance_check system_check rc
    trap 'printf "\nVerification stopped.\n" >&2; exit 130' INT
    while (( SECONDS - start < health_timeout )); do
        remaining=$((health_timeout - SECONDS + start))
        (( remaining > 0 )) || break
        if timeout --foreground "$remaining" aws --region "$region" ec2 describe-instance-status \
                --instance-ids "$instance" --include-all-instances --output json > "$work/health.json"; then
            sample=$(jq -er --arg id "$instance" '.InstanceStatuses |
                if type != "array" then error("Invalid EC2 status response")
                elif length == 0 then {}
                elif length == 1 and .[0].InstanceId == $id then .[0]
                else error("Unexpected EC2 instance in status response") end |
                [.InstanceState.Name, .InstanceStatus.Status, .SystemStatus.Status] |
                map(. // "unavailable") | @tsv' "$work/health.json") || fail 'Could not read the EC2 status response.'
        else
            rc=$?
            (( rc != 124 )) || break
            (( rc != 130 )) || exit 130
            fail 'Could not query EC2 health. Check the AWS error above.'
        fi
        IFS=$'\t' read -r state instance_check system_check <<< "$sample"
        elapsed=$((SECONDS - start))
        if [[ $sample != "$last_sample" ]]; then
            printf '\n  Elapsed %d:%02d\n' "$((elapsed / 60))" "$((elapsed % 60))"
            field 'EC2 state' "$state"
            field 'Instance check' "$instance_check"
            field 'System check' "$system_check"
        fi
        case "$state/$instance_check/$system_check" in
            running/ok/ok) trap - INT; success 'EC2 checks passed.'; return ;;
            */impaired/*|*/*/impaired) fail 'EC2 reports an impaired check. Open EC2 → Status and alarms.' ;;
            stopped/*|stopping/*|shutting-down/*|terminated/*) fail "Instance is $state. Verification stopped." ;;
        esac
        if [[ $sample != "$last_sample" ]]; then
            if [[ $sample == *unavailable* || $sample == *insufficient-data* || $sample == *not-applicable* ]]; then
                note 'EC2 has not reported all checks yet.'
            else
                note 'EC2 checks are still running.'
            fi
        fi
        last_sample=$sample
        delay=$((health_timeout - elapsed))
        (( delay > 0 )) || break
        (( delay <= health_interval )) || delay=$health_interval
        if [[ -t 1 ]]; then
            next_poll=$((SECONDS + delay))
            while (( SECONDS < next_poll )); do
                elapsed=$((SECONDS - start))
                printf '\r  Elapsed %d:%02d · Next check in %2ds · Ctrl-C to stop ' "$((elapsed / 60))" "$((elapsed % 60))" "$((next_poll - SECONDS))"
                sleep 1
            done
            printf '\n'
        else
            printf '  Next check in %ds · Ctrl-C to stop\n' "$delay"
            sleep "$delay"
        fi
    done
    fail 'Timed out waiting for EC2 health after 10 minutes. Open EC2 → Status and alarms.'
}

deletable() {
    if [[ $status == *_IN_PROGRESS || $status == DELETE_COMPLETE || $status == REVIEW_IN_PROGRESS ]]; then
        fail "Stack is $status. Wait for the current operation before destroying it."
    fi
    jq -e '.Stacks[0].EnableTerminationProtection != true' "$work/stack.json" >/dev/null ||
        fail 'Termination protection is enabled. Destroy cancelled.'
}

destroy_lab() {
    local target choice key
    identify_stack "$stack_ref"
    deletable
    target=$stack_id
    heading 'Stack to delete'
    field 'Name' "$(display_target "$stack_name")"
    field 'Account / region' "$account / $region"
    field 'Status' "$status"
    key=$(jq -r '.Stacks[0].Outputs[]? | select(.OutputKey == "KeyPairName") | .OutputValue' "$work/stack.json")
    if [[ -n $key ]]; then field 'SSH key to delete' "$(display_target "$key")"; fi
    printf '\n'
    note 'Deletes the appliance and both disks, and releases the Elastic IP.'
    while true; do
        list_choice 'Delete choice' "$confirm_color" '1) Delete' '2) Cancel' || choice=2
        case "$choice" in
            1) break ;;
            2)
                printf 'Destroy cancelled.\n'
                return ;;
            *) printf 'Select 1 or 2.\n' >&2 ;;
        esac
    done
    identify_stack "$target"
    deletable
    local token wait_status
    token=$(python3 -c 'import uuid; print(uuid.uuid4())')
    if ! aws_call cloudformation list-stack-resources --stack-name "$target" --output json |
        jq -ce '.StackResourceSummaries | arrays' > "$work/delete-inventory.json"; then
        printf '[]\n' > "$work/delete-inventory.json"
    fi
    aws_call cloudformation delete-stack --stack-name "$target" --client-request-token "$token"
    printf '\nDeleting %s ...\n' "$(display_target "$stack_name")"
    monitor_progress delete "$region" "$target" "$work/delete-inventory.json" "$token" || {
        wait_status=$?
        if (( wait_status == 130 )); then
            note 'Stopped monitoring. Check the stack in CloudFormation.'
            exit 130
        fi
        fail 'Deletion did not complete during the wait. Review CloudFormation Events.'
    }
    success "$(display_target "$stack_name" "$success_color") deleted."
}

while [[ ${1:-} == --* ]]; do
    case "$1" in
        --username)
            [[ -z $guide_username ]] || fail 'Supply --username only once.'
            [[ ${2:-} =~ ^[A-Za-z][A-Za-z0-9]{0,23}$ ]] ||
                fail 'Username must start with a letter and contain up to 24 letters or numbers.'
            guide_username=$2
            username=$guide_username ;;
        --region)
            [[ -z $guide_region && -n ${2:-} ]] || fail 'Supply one region with --region.'
            guide_region=$2 ;;
        --public-ip)
            [[ -z $guide_public_cidr ]] || fail 'Supply --public-ip only once.'
            guide_public_cidr=$(management_cidr "${2:-}") ;;
        *) fail "Unknown launcher option: $1" ;;
    esac
    shift 2
done
[[ $# -le 1 ]] || fail 'Usage: bash FortiAIOps_CloudShell.sh [--username NAME] [--public-ip IPV4/32] [--region REGION] [create|verify|destroy]'
action=${1:-menu}
case "$action" in menu|create|verify|destroy) ;; *) fail 'Choose create, verify or destroy.' ;; esac
if [[ -n $guide_region && ( -z $guide_username || ( $action != verify && $action != destroy ) ) ]]; then
    fail 'Use --region with --username NAME and the verify or destroy action.'
fi
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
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
        heading 'FortiAIOps CloudFormation'
        list_choice 'Selection' "$prompt_color" '1) Create' '2) Verify' '3) Destroy' '0) Exit' || exit 0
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
