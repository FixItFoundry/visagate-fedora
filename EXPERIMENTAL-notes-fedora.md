# visagate on Fedora - survival notes

Face unlock for the Logitech BRIO (RGB + IR) on Fedora KDE Plasma.
When dnf/reboots/pip would silently break it, here is what holds it up
and what needs your hands.

## What is installed / relies on

| Piece                                              | Where                                                          | Survives |
|----------------------------------------------------|----------------------------------------------------------------|----------|
| visagate (pip, python3.14)                         | `/usr/local/lib/python3.14/site-packages/visagate`             | Fedora package updates: **yes** (separate tree). Python/Fedora major bump: **no**, see below. |
| Entry points                                       | `/usr/local/bin/visagate{,-auth}` (pip-owned)                  | pip reinstall rewrites them - desired |
| PAM-visible binaries (symlinks)                    | `/usr/bin/visagate -> /usr/local/bin/visagate` etc.            | **yes**; recreated on boot by `visagate-fixup.service` |
| PAM lines (`auth sufficient pam_exec.so quiet /usr/bin/visagate-auth`) | `/etc/pam.d/{sudo,login,kde}`                 | dnf upgrades keep local edits (rpmnew protects them) |
| Lockout-state permission fix (patched `security.py`) | patched in place by `/usr/local/sbin/visagate-fixup.sh`     | **no** if visagate is pip-reinstalled; auto-repaired next boot |
| Stable camera nodes                               | `/dev/brio-rgb` (/dev/video0) + `/dev/brio-ir` (/dev/video2), via `/etc/udev/rules.d/99-brio.rules` | **yes**; recreate with `sudo udevadm trigger --subsystem-match=video4linux` |
| Config/models                                     | `/etc/visagate/config.json`, `/etc/visagate/models/`           | **yes** (on disk) |
| State dirs (tmpfs + logs)                          | `/run/visagate` (1777), `/var/log/visagate` (1777), via `/etc/tmpfiles.d/visagate.conf` | **yes** after boot |

## Safety net

`visagate-fixup.service` (oneshot, multi-user) runs `/usr/local/sbin/visagate-fixup.sh`
at every boot. It is idempotent and:
- recreates `/usr/bin/visagate{,-auth}` if missing,
- re-applies the lockout-perm fix if a pip reinstall reverted `security.py`,
- re-perms `/run/visagate` and `/var/log/visagate`.

Manual run: `sudo /usr/local/sbin/visagate-fixup.sh`

## If something breaks

- **Lock screen falls back to password silently**: check
  `sudo journalctl -t visagate -e` and `sudo visagate log`.
  If you see `execve(/usr/bin/visagate-auth...) failed`, run the fixup above.
- **Camera missing after replug/reboot**: verify `ls -l /dev/brio-*`, then
  `sudo udevadm trigger --subsystem-match=video4linux`.
- **After this**: `sudo visagate test --user jcasco` (look at the camera).

## Fedora release upgrade (e.g. 44 -> 45)

This is the one thing that is deliberately NOT automated:

1. The system default Python bumps (3.14 -> 3.15). The pip install and the
   dnf-installed `python3-opencv`/`python3-pam` live in the old Python's tree
   and become unreachable.
2. Reinstall after upgrading, from a fresh clone (pip is now broken, use the
   vendored wheel path):

   ```sh
   sudo dnf install python3-opencv python3-pam   # new-python opencv with cv2.face
   git clone https://github.com/<upstream>/visagate /tmp/visagate
   sudo pip install --break-system-packages --no-deps /tmp/visagate
   sudo ln -s /usr/local/bin/visagate /usr/bin/visagate
   sudo ln -s /usr/local/bin/visagate-auth /usr/bin/visagate-auth
   sudo /usr/local/sbin/visagate-fixup.sh   # re-applies the perm fix for the new path
   ```

   (`/etc/visagate`, `/etc/pam.d/*`, the udev rule and tmpfiles rule are all
   on disk and survive.)

## Housekeeping

- **PIN** is not set. `sudo visagate disable`/`uninstall` will therefore ask
  for your real password (or `visagate disable -f`). Fine for a passwordless-sudo box.
- **Embarrassing passwords**: none stored. Models are LBPH on disk in
  `/etc/visagate/models` (root-readable).
- Leftover face-auth (unused): `/usr/libexec/face-*`, `pam_face.so`,
  `/usr/share/face-auth/models`, `/etc/face-auth/config.toml`.
  Remove with `make uninstall` in the old `~/face-auth` tree when done with it.