#!/usr/bin/env bash
# visagate-fixup.sh - idempotent repair for the Fedora visagate deployment.
#
# Heals things that updates/reboots can break:
#   1. /usr/bin/visagate{,-auth} (visagate's PAM line hardcodes /usr/bin)
#   2. the lockout-state permission fix (a pip reinstall of visagate reverts
#      security.py: root-created 0600 tmpfs files then make visagate-auth
#      trace back to password at every lock-screen unlock)
#   3. state dir perms (belt & suspenders on top of tmpfiles.d)
# Every step is a no-op when the deployment is already correct.
set -u

SEC=/usr/local/lib/python3.14/site-packages/visagate/security.py
FIXED_PROBE='os.chmod(LOCKOUT_DIR, 0o1777)'
PRISTINE_PROBE='os.chmod(LOCKOUT_STATE_FILE, 0o600)'

# 1. canonical /usr/bin entry points
for b in visagate visagate-auth; do
  if [ ! -e "/usr/bin/$b" ]; then
    if [ -e "/usr/local/bin/$b" ]; then
      ln -s "/usr/local/bin/$b" "/usr/bin/$b"
      echo "recreated /usr/bin/$b -> /usr/local/bin/$b"
    else
      echo "WARN: neither /usr/bin/$b nor /usr/local/bin/$b exists" >&2
    fi
  fi
done

# 2. lockout-state permission fix (the same change we submit upstream)
if [ -f "$SEC" ]; then
  if grep -q "$FIXED_PROBE" "$SEC"; then
    : # already fixed
  elif grep -q "$PRISTINE_PROBE" "$SEC"; then
    python3 - "$SEC" <<'PYEOF'
import sys
p = sys.argv[1]
src = open(p).read()
old = '''    try:
        os.chmod(LOCKOUT_STATE_FILE, 0o600)
    except PermissionError:
        pass'''
new = '''    # state on tmpfs must survive a root-triggered enable: root-created
    # 0o600 files would be unreadable by the unprivileged PAM user (who
    # owns and runs visagate-auth at the lock screen) and make is_locked_out
    # trace back to password fallback. Match the 0o1777 idiom in logging_setup.
    try:
        os.chmod(LOCKOUT_DIR, 0o1777)
        for path in (LOCKOUT_STATE_FILE, LOCKOUT_LOCK_FILE):
            os.chmod(path, 0o666)
    except OSError:
        pass'''
assert old in src, "pristine lockout chmod pattern missing"
src = src.replace(old, new)
open(p, "w").write(src)
print("re-applied lockout perms fix to", p)
PYEOF
  else
    echo "INFO: $SEC has an unexpected lockout-state form; leaving as-is" >&2
  fi
fi

# 3. state dir perms
install -d -m 1777 /run/visagate /var/log/visagate 2>/dev/null || true
chmod 1777 /run/visagate /var/log/visagate 2>/dev/null || true

echo "visagate-fixup done"