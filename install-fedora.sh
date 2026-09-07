#!/usr/bin/env bash
# visagate-fedora installer: deps, pip install, symlinks, udev, tmpfiles, fixup.
set -euo pipefail

echo "==> Installing dependencies"
sudo dnf install -y python3-pam python3-opencv v4l-utils

echo "==> Cloning and installing visagate"
if [ ! -d /tmp/visagate ]; then
  git clone --depth 1 https://github.com/minerofthesoal/visagate /tmp/visagate
fi
sudo pip install --break-system-packages --no-deps /tmp/visagate

echo "==> Canonical /usr/bin entry points (visagate's PAM line hardcodes /usr/bin)"
sudo ln -sf /usr/local/bin/visagate /usr/bin/visagate
sudo ln -sf /usr/local/bin/visagate-auth /usr/bin/visagate-auth

echo "==> Stable BRIO camera nodes"
sudo install -m 0644 99-brio.rules /etc/udev/rules.d/99-brio.rules
sudo udevadm control --reload-rules
sudo udevadm trigger --subsystem-match=video4linux

echo "==> Boot-safe state dirs"
sudo install -m 0644 visagate.conf /etc/tmpfiles.d/visagate.conf
sudo systemd-tmpfiles --create /etc/tmpfiles.d/visagate.conf

echo "==> Fixup service (re-applies the lockout-perm fix + symlinks at boot)"
sudo install -m 0755 visagate-fixup.sh /usr/local/sbin/visagate-fixup.sh
sudo install -m 0644 visagate-fixup.service /etc/systemd/system/visagate-fixup.service
sudo systemctl daemon-reload
sudo systemctl enable --now visagate-fixup.service
sudo /usr/local/sbin/visagate-fixup.sh

echo "==> Done. Next:"
echo "      sudo visagate diag         # confirm /dev/brio-rgb + /dev/brio-ir"
echo "      sudo visagate autosetup    # enroll + PAM wiring (look at the camera)"
echo "      sudo visagate test --user \$USER"