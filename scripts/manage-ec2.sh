#!/usr/bin/env bash
# Manage the lab EC2 instances: start them, stop them, or show their status.
#
#   ./scripts/manage-ec2.sh             show the status of both VMs (same as --status)
#   ./scripts/manage-ec2.sh --status    show the status (read-only)
#   ./scripts/manage-ec2.sh --start     start the VMs and refresh Terraform state
#   ./scripts/manage-ec2.sh --stop      stop the VMs (compute stops billing; disks are kept)
#
# Without --instance the action applies to BOTH VMs (OL9 and OL8). Add --instance ol9 or
# --instance ol8 to act on one. Each VM is handled independently: if one fails, the other
# is still attempted and the script exits 1 at the end.
#
# With no option the script only shows status, so running it bare can never change the
# power state. Exit codes: 0 = done, 1 = could not complete (for any VM), 2 = bad usage.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: manage-ec2.sh [--start | --stop | --status] [--instance ol9|ol8|both]

  (no option) Same as --status.
  --start     Start the VM(s), wait until running, refresh Terraform state (new public
              IP) and print the SSM connect command.
  --stop      Stop the VM(s) and wait until stopped. Compute and the public IP stop
              billing; the disks are kept.
  --status    Show state, status checks and SSM status. Read-only; a stopped VM is a
              normal status (exit 0).
  --instance ol9|ol8|both
              Which VM to act on. Default: both.
  -h, --help  Show this help.
EOF
}

# --- Parse arguments: at most one action ----------------------------------------------
ACTION=""
TARGET="both"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    --start | --stop | --status)
      if [[ -n "$ACTION" ]]; then
        echo "Only one of --start, --stop or --status may be given." >&2
        usage >&2
        exit 2
      fi
      ACTION="$1"
      ;;
    --instance)
      if [[ $# -lt 2 ]]; then
        echo "--instance needs a value: ol9, ol8 or both." >&2
        usage >&2
        exit 2
      fi
      TARGET="$2"
      shift
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done
case "$TARGET" in
  ol9 | ol8) TARGETS=("$TARGET") ;;
  both) TARGETS=(ol9 ol8) ;;
  *)
    echo "Unknown instance: $TARGET (use ol9, ol8 or both)." >&2
    usage >&2
    exit 2
    ;;
esac
ACTION="${ACTION:---status}"

# --- Shared setup ---------------------------------------------------------------------
cd "$(dirname "$0")/.."

REGION=$(terraform output -raw region)
PROFILE=$(terraform output -raw profile)
AWS=(aws)
[[ -n "$PROFILE" ]] && AWS+=(--profile "$PROFILE")

if ! "${AWS[@]}" sts get-caller-identity > /dev/null 2>&1; then
  echo "AWS credentials missing or expired (profile: ${PROFILE:-default}). Re-authenticate, e.g. 'aws sso login --profile ${PROFILE:-<profile>}', then retry." >&2
  exit 1
fi

instance_state() {
  "${AWS[@]}" ec2 describe-instances --region "$REGION" --instance-ids "$ID" \
    --query 'Reservations[0].Instances[0].State.Name' --output text
}

# --- Actions --------------------------------------------------------------------------
do_start() {
  local state
  state=$(instance_state)
  if [[ "$state" == "stopping" ]]; then
    echo "Instance is still stopping; waiting for it to stop first..."
    "${AWS[@]}" ec2 wait instance-stopped --region "$REGION" --instance-ids "$ID"
  fi
  "${AWS[@]}" ec2 start-instances --region "$REGION" --instance-ids "$ID" > /dev/null
  "${AWS[@]}" ec2 wait instance-running --region "$REGION" --instance-ids "$ID"

  # Refresh-only: updates state/outputs (new public IP); never changes infrastructure.
  terraform apply -refresh-only -auto-approve > /dev/null

  echo "Started $TARGET ($ID) in $REGION"
  terraform output -raw "$SSM_OUTPUT"
  echo
}

do_stop() {
  "${AWS[@]}" ec2 stop-instances --region "$REGION" --instance-ids "$ID" > /dev/null
  "${AWS[@]}" ec2 wait instance-stopped --region "$REGION" --instance-ids "$ID"
  echo "Stopped $TARGET ($ID) in $REGION"
}

do_status() {
  local state type az launch public_ip private_ip
  read -r state type az launch public_ip private_ip < <(
    "${AWS[@]}" ec2 describe-instances --region "$REGION" --instance-ids "$ID" \
      --query 'Reservations[0].Instances[0].[State.Name,InstanceType,Placement.AvailabilityZone,LaunchTime,PublicIpAddress,PrivateIpAddress]' \
      --output text
  )

  echo "Instance      : $ID ($TARGET)"
  echo "Region / zone : $REGION / $az"
  echo "State         : $state"
  echo "Type          : $type"
  echo "Launched      : $launch"
  echo "Public IP     : ${public_ip/None/-}"
  echo "Private IP    : ${private_ip/None/-}"

  if [[ "$state" != "running" ]]; then
    echo
    echo "Instance is $state: skipping status checks and SSM."
    [[ "$state" == "stopped" ]] && echo "Compute is not billed while stopped; the disk still is. Start it with ./scripts/manage-ec2.sh --start --instance $TARGET"
    return 0
  fi

  local instance_check system_check
  read -r instance_check system_check < <(
    "${AWS[@]}" ec2 describe-instance-status --region "$REGION" --instance-ids "$ID" \
      --query 'InstanceStatuses[0].[InstanceStatus.Status,SystemStatus.Status]' --output text
  ) || true
  echo
  echo "Status checks : instance=${instance_check:-unknown} system=${system_check:-unknown}"

  local ssm_line ping last_ping agent platform platform_version
  ssm_line=$(
    "${AWS[@]}" ssm describe-instance-information --region "$REGION" \
      --filters "Key=InstanceIds,Values=$ID" \
      --query 'InstanceInformationList[0].[PingStatus,LastPingDateTime,AgentVersion,PlatformName,PlatformVersion]' \
      --output text
  )
  if [[ -z "$ssm_line" || "$ssm_line" == "None" ]]; then
    echo "SSM           : not registered (the agent may still be starting; see Troubleshooting in the README)"
  else
    # Split on tabs only: the platform name contains spaces.
    IFS=$'\t' read -r ping last_ping agent platform platform_version <<< "$ssm_line"
    echo "SSM           : $ping (last ping $last_ping)"
    echo "SSM agent     : $agent on $platform $platform_version"
    if [[ "$ping" != "Online" ]]; then
      echo "WARNING: the instance is running but SSM is not Online, so sessions will fail."
    fi
  fi
}

# --- Run the action for each target, independently -------------------------------------
FAILED=()
FIRST=1
for TARGET in "${TARGETS[@]}"; do
  [[ $FIRST -eq 0 ]] && echo
  FIRST=0
  echo "=== $TARGET ==="

  if ! ID=$(terraform output -raw "${TARGET}_instance_id" 2> /dev/null) || [[ -z "$ID" ]]; then
    echo "No $TARGET instance found in the Terraform state. Has 'terraform apply' been run?" >&2
    FAILED+=("$TARGET")
    continue
  fi
  SSM_OUTPUT="${TARGET}_ssm_command"

  # A subshell with its own 'set -e' so a failure aborts only this VM's action, not the loop.
  set +e
  (
    set -e
    case "$ACTION" in
      --start) do_start ;;
      --stop) do_stop ;;
      --status) do_status ;;
    esac
  )
  rc=$?
  set -e
  if [[ $rc -ne 0 ]]; then
    echo "FAILED: $ACTION for $TARGET (exit $rc)" >&2
    FAILED+=("$TARGET")
  fi
done

if [[ ${#FAILED[@]} -gt 0 ]]; then
  echo >&2
  echo "Could not complete $ACTION for: ${FAILED[*]}" >&2
  exit 1
fi
