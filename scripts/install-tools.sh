#!/usr/bin/env bash
# Install the lab tools on the Oracle Linux 9 host.
#
# Run ON THE VM, as a normal user with sudo (e.g. in a Session Manager session),
# once after each rebuild. Safe to re-run. Not part of the Terraform deployment.
# ansible-builder is deliberately not installed here: see the README (Python 3.12 venv).
#
# LAB ONLY - NEVER RUN THIS ON THE BASTION OR ANY SHARED/PRODUCTION HOST.
# It runs a full `dnf update`, installs Python 3.12 (which can pull in a newer OpenSSL)
# and restarts sshd. On a shared host a mistake here can break SSH logins for everyone.
# The container built in the lab is moved to the bastion instead: see the README
# ("Moving the container to the bastion").
set -euo pipefail

# Guard against an accidental run on the wrong host. This is a speed bump, not a
# security control. Non-interactive runs can set INSTALL_TOOLS_CONFIRM=lab.
if [[ "${INSTALL_TOOLS_CONFIRM:-}" != "lab" ]]; then
  echo "This script runs a full system update and restarts sshd. LAB VM ONLY." >&2
  read -r -p "Type 'lab' to confirm this is the lab VM: " answer
  if [[ "${answer}" != "lab" ]]; then
    echo "Aborted." >&2
    exit 1
  fi
fi

# Packages from the OS repositories (dnf).
OS_PACKAGES=(ansible-core podman python3.12 python3.12-pip openssh openssh-server openssh-clients)

echo "==> Running a System update"
sudo dnf update -y

echo "==> Installing OS packages: ${OS_PACKAGES[*]}"
sudo dnf install -y "${OS_PACKAGES[@]}"
sudo systemctl restart sshd

echo "==> Installed versions"
ansible --version | head -1
podman --version
python3.12 --version
pip3.12 --version
