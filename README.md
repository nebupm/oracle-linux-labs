# Lab EC2 (Oracle Linux 9 + SSM)

A single small EC2 instance for running one Podman container. It has **no inbound
ports**: you reach it with AWS Systems Manager (SSM) Session Manager, which uses an
outbound connection from the instance's SSM agent.

All settings live in `variables.tf` (with defaults) and are overridden in
`terraform.tfvars`. Copy `terraform.tfvars.example` to `terraform.tfvars` to start.

## Prerequisites

| Tool | Check |
|---|---|
| Terraform >= 1.5 | `terraform version` |
| AWS CLI v2 | `aws --version` |
| Session Manager plugin | `session-manager-plugin` (prints a success message) |
| An AWS profile with SSO/STS credentials | `aws sts get-caller-identity --profile <profile>` |

Install the Session Manager plugin (macOS):

```bash
brew install --cask session-manager-plugin
```

Other platforms: see the AWS documentation for "Install the Session Manager plugin".

Set `aws_profile` and `region` in `terraform.tfvars`, then log in:

```bash
aws sso login --profile <profile>
```

Your IAM identity needs permission to create IAM roles (the instance gets an SSM
role) and to call `ssm:StartSession` on the instance.

## Get started

```bash
terraform init
terraform apply
```

Wait a couple of minutes after the apply: the instance installs the SSM agent on
first boot and then registers with SSM. Check it is registered:

```bash
aws --profile <profile> ssm describe-instance-information --region <region>
```

## Connect

```bash
$(terraform output -raw ol9_ssm_command)
```

This prints and runs `aws ssm start-session ...` for the instance using the profile
and region from your configuration. Use `ol8_ssm_command` for the OL8 VM.

Or use the script, which checks your credentials first and lands you as `ec2-user`
(a plain `start-session` lands as `ssm-user`):

```bash
./scripts/ssm-login.sh          # OL9 (default)
./scripts/ssm-login.sh ol8      # OL8
```

It needs no SSH key. Exit codes: 0 = session ended normally, 1 = could not connect
(VM not deployed, or credentials missing or expired), 2 = bad usage.

## SSH over SSM

The VM has no inbound ports, but you can still use a normal SSH client. SSH runs
through the SSM channel: the SSH client's `ProxyCommand` starts
`aws ssm start-session` with the `AWS-StartSSHSession` document, and the SSH traffic
travels inside the connection the SSM agent opened outbound. No security group rule
is involved.

This needs, on the VM: `sshd` running and your public key authorised for `ec2-user`
(the key pair in `public_key_path` provides it). On your machine: the Prerequisites
above, and the matching private key.

### Log in

```bash
./scripts/ssh-login.sh          # OL9 (default)
./scripts/ssh-login.sh ol8      # OL8
```

This opens an interactive shell on the VM and stays open until you log out. It reads
the instance ID from `terraform output`, checks that your AWS credentials are valid,
then runs `ssh -F .mysshconfig ec2-user@<instance-id>`. Exit codes: 0 = session ended
normally, 1 = could not connect, 2 = bad usage.

###  VM Bash Prompt

In order to differentiate between the VM's versions, update the bash prompt of each VM with the ol version.
Update the following line into the `~/.bashrc` file of the logged on user.

```bash
PS1="[\u@\h:\l \W][$(grep -E "^ID=|^VERSION=" /etc/os-release | sort | awk -F "=" '{printf("%s-",$NF)} END {printf("\n")}' | sed s/-$//g | sed s/\"//g)]\\$ "
```

Once done the prompt should look like follows

```bash
[ec2-user@ip-10-0-0-94:0 ~][ol-9.3]$ uname -n
ip-10-0-0-94.eu-west-2.compute.internal
[ec2-user@ip-10-0-0-94:0 ~][ol-9.3]$
```

### Configuration: `.mysshconfig`

```bash
host i-* mi-*
    ProxyCommand sh -c "aws --profile <profile> ssm start-session --target %h --document-name AWS-StartSSHSession --parameters 'portNumber=%p'"
    ServerAliveInterval 30
    ServerAliveCountMax 3
    WarnWeakCrypto no
    IdentityFile <path-to-private-key>
```

Edit `<profile>` to your AWS profile and `<path-to-private-key>` to the private key
that matches `public_key_path` (for example `.keys/lab-ec2-instance`). The keepalive
settings send a probe every 30 seconds and drop the connection after 3 missed replies.

### Copy files with `scp-login.sh`

A thin wrapper on `scp` that resolves the instance ID, checks your AWS credentials and
runs `scp -F .mysshconfig` for you. A path that starts with `:` is on the VM; every other
path is local. The VM is `ol9` (default) or `ol8`, given first.

```bash
./scripts/scp-login.sh ./file.tar :/tmp/                  # upload to OL9
./scripts/scp-login.sh ol8 -r ./dir :/home/ec2-user/      # upload a directory to OL8
./scripts/scp-login.sh ol8 :/var/log/messages ./          # download from OL8
```

All other arguments go to `scp` unchanged (`-r`, `-p`, `-P`, `-v`). Exactly one side must
be the VM, either the destination or the sources, so a forgotten `:` cannot silently make
a local copy; otherwise it prints the usage and exits 2. Exit codes: `scp`'s own status,
1 = could not connect (VM not deployed, or credentials missing or expired), 2 = bad usage.
It uses `.mysshconfig` and its `IdentityFile` as `ssh-login.sh` does.

### Copy files and forward ports

The same config works for other SSH tools:

```bash
# Copy a file to the VM
scp -F .mysshconfig ./file ec2-user@"$(terraform output -raw ol9_instance_id)":/tmp/

# Forward a local port to a port on the VM
ssh -F .mysshconfig -N -L <local-port>:localhost:<instance-port> \
  ec2-user@"$(terraform output -raw ol9_instance_id)"
```

### After a rebuild

A rebuilt VM has a new instance ID and a new host key, so SSH accepts it the first
time without a prompt. If you ever see a "host key changed" error for an ID, clear the
old entry with `ssh-keygen -R <instance-id>`.

## Port forwarding

Forward a port on your machine to a port on the instance, for example to reach a
container that listens on the instance:

```bash
aws --profile <profile> ssm start-session --region <region> \
  --target "$(terraform output -raw ol9_instance_id)" \
  --document-name AWS-StartPortForwardingSession \
  --parameters '{"portNumber":["<instance-port>"],"localPortNumber":["<local-port>"]}'
```

Then open `http://localhost:<local-port>`. The container must publish its port on the
instance (for example `podman run -p <instance-port>:<container-port> ...`). No
security group rule is needed.

## Install Ansible and Podman (after a rebuild)

These steps run **on the VM** and are only needed after the VM is rebuilt. They are not
part of the Terraform deployment.

> **Lab only.** These steps are for the lab VM. **Never run `scripts/install-tools.sh`
> on the bastion or any shared or production host:** it runs a full system update,
> installs Python 3.12 and restarts `sshd`, which can break SSH logins for everyone on a
> shared host. To use the container on the bastion, see
> [Moving the container to the bastion](#moving-the-container-to-the-bastion).
> The script asks you to type `lab` before it does anything; for a non-interactive run,
> set `INSTALL_TOOLS_CONFIRM=lab`.

### 1. Get the script onto the VM
We can use SSM or SSH.

#### Use SSM

Copy the file through SSM. This writes it to `/tmp` on the VM:

```bash
ID=$(terraform output -raw ol9_instance_id)
REGION=$(terraform output -raw region)
PROFILE=$(terraform output -raw profile)

f=scripts/install-tools.sh
aws ${PROFILE:+--profile "$PROFILE"} ssm send-command --region "$REGION" \
  --instance-ids "$ID" --document-name AWS-RunShellScript \
  --parameters "commands=[\"echo $(base64 < "$f" | tr -d '\n') | base64 -d > /tmp/$(basename "$f")\"]" \
  > /dev/null
```

Alternatively, open a session and paste the file into a heredoc
(`cat > install-tools.sh <<'EOF' ... EOF`).

#### Use SSH

Transfer using SCP.
Get the instance ID of the required VM.
1. OL8 VM : `terraform output -raw ol8_instance_id`
2. OL8 VM : `terraform output -raw ol9_instance_id`

Build the command.
`scp -F .mysshconfig <Source File> ec2-user@<VM Instance ID from above>:.`

Or we can use the script : `scripts/scp-login.sh`

This will assume that the file is copied to the home directory of `ec2-user`.

Example:

```bash
scp -F .mysshconfig ./scripts/install-tools.sh  ec2-user@"$(terraform output -raw ol9_instance_id)":.
```

### 2. Install the tools

Open an **SSM session** (`$(terraform output -raw ol9_ssm_command)`), not an SSH session, and
run as the normal session user (it uses `sudo` itself):

```bash
bash /tmp/install-tools.sh
```

What `scripts/install-tools.sh` does, in this order:

1. Runs a full system update (`sudo dnf update -y`).
2. Installs `ansible-core`, `podman`, `python3.12`, `python3.12-pip`, `openssh`,
   `openssh-server` and `openssh-clients` with `dnf` from the OS repositories.
3. Restarts `sshd`.
4. Prints the installed `ansible`, `podman`, `python3.12` and `pip3.12` versions.

It installs no `pip` packages and no `ansible-builder` (see step 3). It is safe to
re-run: packages that are already up to date are left as they are.

**Do not remove the system update, the `openssh` packages or the `sshd` restart.**
Installing Python 3.12 pulls in a newer OpenSSL. If `sshd` stays on its old build, every
new SSH login fails (`Connection closed by UNKNOWN port 65535`, and
`OpenSSL version mismatch` in `journalctl -u sshd`). Updating OpenSSH together with
OpenSSL, then restarting `sshd`, prevents that.

The first run is slow, because the image is older than the repositories and many
packages are updated. Run it from an SSM session, since new SSH connections can fail
briefly while the update runs; an SSH session that is already open is not affected.

A reboot is optional. The tools and SSH work without one, but the new kernel only takes
effect after a restart, for example `./scripts/manage-ec2.sh --stop` then `./scripts/manage-ec2.sh --start`.

Podman runs rootless for the session user straight away. Check it with
`podman --version`.

### 3. Optional: ansible-builder in a Python 3.12 venv

`ansible-builder` is kept out of the system Python and runs from a virtual environment
tied to Python 3.12, which Oracle Linux 9 provides alongside the default 3.9. These are
manual steps; nothing here is automated. Run them as the normal session user.

Python 3.12 and `pip` are already installed by `scripts/install-tools.sh` (step 2). The
system `python3` stays at 3.9, so `dnf` and `ansible-core` are unaffected. Check it:

```bash
python3.12 --version
```

Create the venv with the 3.12 interpreter and install `ansible-builder` into it:

```bash
python3.12 -m venv ~/venvs/ansible-builder
source ~/venvs/ansible-builder/bin/activate
python --version            # should print Python 3.12.x
pip install ansible-builder
ansible-builder --version
deactivate
```

Use it later by activating the venv first:

```bash
source ~/venvs/ansible-builder/bin/activate
ansible-builder build ...    # needs Podman (step 2) to build images
deactivate
```

To remove it, delete the directory: `rm -rf ~/venvs/ansible-builder`.

## Moving the container to the bastion

The lab VM is where the custom container is built and tested. The bastion is a shared
production host, so the container is moved there as an image, and **nothing else is
installed or updated on the bastion**. The container carries its own Python and
libraries, so the bastion needs only a container runtime.

### Why not run the lab install script there

`scripts/install-tools.sh` runs a full system update, installs Python 3.12 and restarts
`sshd`. In the lab, installing Python 3.12 upgraded OpenSSL while `sshd` stayed on its
old build, and every new SSH login failed. On a shared bastion that would lock out every
team that uses it. Python updates, `dnf update` and `sshd` restarts are out of scope for
the bastion unless they go through change control.

### 1. Compare the lab and the bastion

Run the same read-only script on both hosts and compare the output. It makes no changes
to packages or services, uses no `sudo` and makes no network calls. The only thing it
creates is a temporary directory under `/tmp` for the Ansible tools, which it removes
when it exits:

```bash
bash scripts/bastion-check.sh
```

(Copy it to the host as in [step 1 above](#1-get-the-script-onto-the-vm), or paste it
into a session.) Pay attention to:

- **`podman --version`:** images are portable between Podman versions, but Quadlet and
  some build features depend on the version. If the bastion's Podman is older than the
  lab's, test the exact steps on a lab VM with the same Podman version before the move.
- **`openssl-libs` and `openssh-server`:** these must stay in step with each other.
- **Rootless prerequisites:** the user has `subuid` and `subgid` entries, and there is
  free space for the image.

The script also inventories Ansible and Python, to help write a requirements file:

- **Ansible:** the `ansible --version` output, the collections found in every search
  path, and the same collections as `requirements.yml` entries you can paste. If no
  collection directory exists, it says so and prints the search paths.
- **Collection dependencies:** the `requirements.txt` and `bindep.txt` files shipped
  inside each installed collection, which are the Python and system packages the
  collections declare.
- **Python:** the interpreters installed, `pip freeze` for the system Python, and for
  each virtual environment under `~/venvs` (plus the active one). Other virtual
  environments under the home directory are listed by name only.
- **Tools:** whether `ansible-builder`, `ansible-runner`, `ansible-navigator` and
  `ansible-lint` are on the `PATH`.

Limits to keep in mind when turning the output into a requirements file:

- `pip freeze` lists everything installed in an environment, including indirect
  dependencies. It does not say which ones were chosen on purpose, so trim it.
- It only covers the user running the script. Other users' homes, `/root`, virtual
  environments outside `~/venvs`, and anything inside containers or execution-environment
  images are not inspected. Run it as those users, or inspect the images, to cover them.
- The `requirements.yml` output is built from the collection list. Check it against a
  real bastion before relying on it.

### 2. Save the image on the lab VM

```bash
podman save --format oci-archive -o app.tar <image>:<tag>
sha256sum app.tar
```

### 3. Copy it to the bastion

Use whatever route the bastion allows (for example `scp`, a file share or an approved
artifact store), then verify the file arrived intact:

```bash
sha256sum app.tar          # must match the checksum from step 2
```

### 4. Load and run it on the bastion

```bash
podman load -i app.tar
podman images
```

Run it as a service with the Quadlet steps in
[Run a container as a service](#run-a-container-as-a-service-quadlet), or with
`podman run` for a one-off check. This needs no package installs.

### If the bastion needs Podman installed or changed

That is a package change on a shared host, so treat it as a change:

1. Preview first, with nothing installed: `sudo dnf install --assumeno podman`.
2. If the preview lists `openssl*`, `openssh*`, `glibc` or `systemd`, stop and raise it
   through change control.
3. Take a VM snapshot first, keep VMware console access (it does not depend on `sshd`),
   and agree a window with the other teams.
4. After the change, run `bash scripts/bastion-check.sh` again and confirm `sshd` works
   with a new login before closing the window.

### Rebooting and the kernel

Python, OpenSSL and container changes do not need a reboot. Only a kernel update does,
and it is not needed to run containers, so leave the kernel alone on the bastion. Ksplice
was considered and not used.

## Run a container as a service (Quadlet)

Podman has no background daemon. To run a container like a normal system service
(start at boot, restart on failure), describe it in a Quadlet `.container` file and let
systemd manage it. This example runs the container rootless as `ec2-user`.

Run these on the VM as `ec2-user` (for example over [SSH over SSM](#ssh-over-ssm)), so
the user's systemd session is available.

### 1. Create the unit file

```bash
mkdir -p ~/.config/containers/systemd
cat > ~/.config/containers/systemd/app.container <<'EOF'
[Unit]
Description=Lab container

[Container]
Image=<registry>/<image>:<tag>
ContainerName=app
PublishPort=<host-port>:<container-port>
# Environment=KEY=value
# Volume=%h/app-data:/data:Z

[Service]
Restart=always

[Install]
WantedBy=default.target
EOF
```

- `<host-port>` must be 1024 or higher for a rootless container.
- The file name sets the service name: `app.container` becomes `app.service`.
- `:Z` on a volume relabels it for SELinux, which is enforcing on Oracle Linux 9.
- The VM pulls the image over the internet, so it needs outbound access.

### 2. Start it

```bash
systemctl --user daemon-reload      # Quadlet generates app.service from the file
systemctl --user start app.service
```

There is no `enable` step: the `[Install]` section is applied by Quadlet when it
generates the unit.

### 3. Start at boot

User services only run while the user has a session. Enable lingering so the container
starts when the VM boots, with nobody logged in, and after each start of the VM:

```bash
sudo loginctl enable-linger ec2-user
```

### 4. Check and manage it

```bash
systemctl --user status app.service
journalctl --user -u app.service -n 50      # container logs
podman ps                                   # the running container
systemctl --user restart app.service
systemctl --user stop app.service
```

After editing the `.container` file, run `systemctl --user daemon-reload` and restart
the service. To remove it, stop the service and delete the file.

### 5. Reach it from your machine

Use [port forwarding](#port-forwarding), with `<instance-port>` set to the
`<host-port>` above.

## Second VM: Oracle Linux 8

A second instance runs Oracle Linux 8. It has the same size, subnet, security group, key
pair, instance profile and SSM bootstrap as the OL9 VM, and is created by the same
Terraform (`aws_instance.lab_ol8`). Its name tag is `<name_prefix>-lab-ol8-podman`, and
the image comes from `ol8_ami_name_pattern`. OL9 settings use the matching `ol9_` prefix.

The newest official Oracle Linux 8 image is deprecated and from early 2024, so run
`sudo dnf update -y` after your first session. Do not install Python or other packages
that pull in a newer OpenSSL without updating OpenSSH too (see
[Troubleshooting](#troubleshooting)).

### Connect

```bash
$(terraform output -raw ol8_ssm_command)             # shell over SSM
terraform output -raw ol8_instance_id                # instance ID, for ssh and scp
terraform output -raw ol8_private_ip                 # private IP, for SSH from the OL9 VM
terraform output -raw ol8_public_ip                  # public IP (empty while stopped)
```

`./scripts/manage-ec2.sh --start --instance ol8` (and `--stop`, `--status`) manage this
VM alone. Without `--instance`, the script acts on both VMs.

### SSH from the OL9 VM to the OL8 VM

Both VMs are in the same subnet and the same security group. The security group allows
SSH (TCP 22) only from members of that group, so the two VMs can reach each other and the
internet cannot reach either. The traffic stays inside the VPC, so VPC Block Public
Access does not apply.

Use SSH agent forwarding so the private key stays on your machine and is never copied to
a VM:

```bash
ssh-add .keys/lab-ec2-instance                       # once per login, on your machine
ssh -A -F .mysshconfig ec2-user@"$(terraform output -raw ol9_instance_id)"   # onto OL9
ssh ec2-user@<ol8-private-ip>                        # from OL9 onto OL8
```

Notes:

- `-A` is given on the command line, not set globally in `.mysshconfig`, so it is only
  used when you ask for it.
- While you are connected, anyone with root on the OL9 VM could use your forwarded agent
  to reach other hosts. That is acceptable for a lab; do not use it on shared hosts.
- If the connection hangs, check that both VMs use the lab security group and that the
  SSH rule is present: `aws ec2 describe-security-groups` should show a TCP 22 rule whose
  source is the group itself.
- The OL8 and OL9 OpenSSH versions interoperate, but the OL8 VM's `sshd` is older, so a
  warning about older algorithms is possible.

### Applying this change safely

Both instances ignore changes to `associate_public_ip_address`. A stopped instance has no
public IP, so without this, a `terraform plan` run while a VM is stopped would try to
**replace** it. The trade-off is that a deliberate change to that variable has no effect
on an existing VM until it is recreated.

Whatever the VM power state, check that the plan shows no replacement (`must be replaced`)
of `aws_instance.lab_ol9` or `aws_instance.lab_ol8` before applying. A rename of a
resource in the code shows as `has moved`, which is only a state change.

## Stop, start and delete the VMs

One script manages the power state of both VMs. With no option it only shows status, so
running it bare can never start or stop anything:

```bash
./scripts/manage-ec2.sh             # status of both VMs (same as --status)
./scripts/manage-ec2.sh --stop      # stops both; compute and public IP stop billing
./scripts/manage-ec2.sh --start     # starts both, refreshes state and prints the SSM commands
./scripts/manage-ec2.sh --status    # shows the current status; changes nothing
./scripts/manage-ec2.sh --delete    # destroys the VM(s) and their disks (asks first)
./scripts/manage-ec2.sh --help      # usage
./scripts/manage-ec2.sh --stop --instance ol8   # act on one VM: ol9 or ol8 (default: both)
```

Each VM is handled independently: if one fails, the other is still attempted and the
script exits 1 at the end. A VM that is not deployed (deleted) is reported by `--status`
and skipped by `--start` and `--stop` when both are selected; naming it with `--instance`
is an error. An unknown option, more than one action, or a bad `--instance` value prints the usage and exits 2 without doing
anything. It reads the instance IDs, region and profile from `terraform output` and checks
your AWS credentials first.

The public IP changes on each start; SSM access is unaffected.

### `--start`

Starts each selected VM (waiting first if it is still stopping), waits until it is running,
then runs `terraform apply -refresh-only -auto-approve`. That only records the new public
IP in the state and outputs; it cannot create, change or destroy resources. It then
prints its SSM connect command.

### `--stop`

Stops each selected VM and waits until it is stopped. Stopping an already stopped VM
is harmless. The disks are kept.

### `--status`

The default when no option is given. Read-only and safe to run at any time. For each
selected VM it shows:

- **Instance:** state, type, zone, launch time, and public and private IP.
- **Status checks:** the EC2 instance and system checks (only while running).
- **SSM:** whether the instance is registered and `Online`, the last ping time, and the
  agent version and platform (only while running).

A stopped instance is a normal status, not an error: it reports it and exits 0. If the
instance is running but SSM is not `Online`, it prints a warning, because sessions will
fail until the agent reconnects (see [Account constraints](#account-constraints) and
Troubleshooting).

### `--delete`

Destroys the selected VM(s) through Terraform and leaves the VPC, subnet, route table,
security group, key pair and IAM untouched. **The root disk is lost**, along with anything
on it (venvs, Podman images, files): save what matters first, for example with
`podman save` and `scripts/scp-login.sh`.

```bash
./scripts/manage-ec2.sh --delete                    # both VMs
./scripts/manage-ec2.sh --delete --instance ol8     # one VM
./scripts/manage-ec2.sh --delete --instance ol8 --yes   # no prompt, for scripted use
```

It runs `terraform plan` with `-var <vm>_enabled=false` and `-target aws_instance.lab_<vm>`
for each VM that exists, shows the plan, and refuses unless the plan is exactly the
instance(s) destroyed and nothing else. It then asks you to type the VM name (`ol8`,
`ol9` or `both`). Without a terminal it refuses unless `--yes` is given. It applies the
saved plan that was shown, so what runs is what you saw.

The script does not edit any file. Set the toggle in `terraform.tfvars` so the deletion
sticks; otherwise the next `terraform apply` recreates the VM:

```hcl
ol8_enabled = false
```

To recreate a VM, set its toggle back to `true` (or remove the line; the default is
`true`) and run `terraform apply`. It comes back with a new instance ID, new IP addresses
and a fresh disk, and `user_data` reinstalls the SSM agent. Run
[Install Ansible and Podman](#install-ansible-and-podman-after-a-rebuild) again if needed.
The toggles are `ol9_enabled` and `ol8_enabled` in `variables.tf`; while a VM is disabled,
its `ol9_*` or `ol8_*` outputs are `null`.

Exit codes: 0 = done, 1 = could not complete for at least one VM (credentials missing or
expired, a named VM that is not deployed, a cancelled or refused delete), 2 = bad usage.

## Useful outputs

```bash
terraform output                      # everything
terraform output ol9_public_ip        # same four outputs for each VM:
terraform output ol8_public_ip        #   <ol9|ol8>_instance_id, _public_ip, _private_ip, _ssm_command
terraform output ssm_role_name        # shared: region, profile, ssm_role_name
```

## Account constraints

Two properties of the target AWS account affect this lab. Both were found the hard way:
everything in the VPC, security group and IAM looked correct, yet SSM never connected.

### VPC Block Public Access

The account has VPC Block Public Access turned on for the region in `block-ingress`
mode. It blocks internet gateway traffic for every VPC in the region unless the VPC or
subnet has an exclusion. In practice this also stops **outbound** traffic from a public
subnet: SSH, the first-boot download of the SSM agent and the agent's own connection to
AWS all time out, even though routes, security groups and network ACLs are correct.

The Terraform handles this with `aws_vpc_block_public_access_exclusion`, which exempts
only the lab subnet:

- The mode is `allow-bidirectional` (variable `bpa_exclusion_mode`). `allow-egress` did
  not work in this account.
- Inbound traffic is still denied, because the security group has no inbound rules.
- The exclusion applies to this subnet only; the account-wide setting is unchanged.
- Creating it needs the `ec2:CreateVpcBlockPublicAccessExclusion` permission. If the
  apply fails on it with an access-denied error, ask the owner of the account policy, or
  use VPC endpoints for SSM and S3 instead of the internet gateway.
- It can take a couple of minutes to become active. The instance waits for it, and the
  first-boot script retries its download for about four minutes.

### Minimum instance size

`t3.medium` (2 vCPU, 4 GiB) is the smallest size verified to work.

- With `t3.micro` (1 GiB) the SSM agent registered and then went silent. The cause was
  not proven, but the instance sat at high CPU with almost no network traffic while the
  account's automated agents (patching, threat detection and vulnerability scanning,
  applied to every instance by account-wide automation) ran at boot.
- `t3.large` also worked. `t3.small` (2 GiB) is untested.

Set the size with `instance_type` in `terraform.tfvars`. Changing it stops, resizes and
restarts the instance in place; the public IP changes.

## Troubleshooting

- **SSH over SSM fails with `Connection closed by UNKNOWN port 65535`, but SSM sessions
  work:** `sshd` is probably out of step with OpenSSL after a package install. Check
  `journalctl -u sshd -n 20` for `OpenSSL version mismatch`. Fix it in an SSM session with
  `sudo dnf update -y openssh openssh-server openssh-clients` and
  `sudo systemctl restart sshd`. `scripts/install-tools.sh` already does this.
- **Registers in SSM, then goes quiet (`TargetNotConnected`, sessions stuck in
  `Connecting`, Run Command stays `Pending`):** see [Account constraints](#account-constraints).
  Check the Block Public Access exclusion is active and the instance is at least
  `t3.medium`.
- **Instance not listed in SSM:** wait a few minutes, then check
  `/var/log/cloud-init-output.log` on the instance (the agent is installed by
  `user_data.sh.tftpl`). The instance needs outbound HTTPS to the internet.
- **SSH over SSM exits or shows an error:** run `./scripts/ssh-login.sh` and read the
  message. Typical causes are an expired login (`aws sso login`), the VM not yet
  registered in SSM, or a profile or key path in `.mysshconfig` that doesn't match.
- **`SessionManagerPlugin is not found`:** install the plugin (see Prerequisites).
- **`ExpiredToken` / credentials errors:** run `aws sso login --profile <profile>`.
- **Patch the image:** the Oracle Linux 9 AMI is from 2024; run `sudo dnf update -y`
  after your first session.

## Tear down

```bash
terraform destroy
```
