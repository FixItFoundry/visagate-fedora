#!/usr/bin/env bash
# visagate-fixup.sh - idempotent repair for the Fedora visagate deployment.
#
# Heals things that updates/reboots can break:
#   1. /usr/bin/visagate{,-auth} (visagate's PAM line hardcodes /usr/bin)
#   2. lockout-state + pin.json permission fixes across Python versions
#      (handles both pristine visagate installs and older visagate-fedora edits)
#   3. state dir perms (belt & suspenders on top of tmpfiles.d)
#   4. optional hardware-gated IR LED perms on ASUS Zenbook A16 (UX3607OA)
# Every step is a no-op when the deployment is already correct.
set -u

is_zenbook_a16() {
  local compat="/sys/firmware/devicetree/base/compatible"
  [ -r "$compat" ] && tr '\0' '\n' < "$compat" | grep -Fxq -e 'asus,zenbook-a16-ux3607oa' -e 'asus,ux3607oa'
}

resolve_visagate_dir() {
  local d=""
  d=$(python3 -c 'import importlib.util, pathlib; sp = importlib.util.find_spec("visagate"); print(pathlib.Path(sp.origin).parent if sp and sp.origin else "")' 2>/dev/null || true)
  if [ -n "$d" ] && [ -d "$d" ]; then
    printf '%s\n' "$d"
    return 0
  fi
  for cand in /usr/local/lib/python3.*/site-packages/visagate /usr/lib/python3.*/site-packages/visagate; do
    if [ -d "$cand" ]; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  return 1
}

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

PKG_DIR=$(resolve_visagate_dir || true)

# 2. lockout-state permission fix (works on pristine visagate + upgrades from v1 fixup)
if [ -n "$PKG_DIR" ] && [ -f "$PKG_DIR/security.py" ]; then
  SEC="$PKG_DIR/security.py"
  if grep -q "os.O_TRUNC, 0o666" "$SEC"; then
    : # already on v2 in-place truncation fix
  elif grep -q "os.replace(tmp, LOCKOUT_STATE_FILE)" "$SEC"; then
    python3 - "$SEC" <<'PYEOF'
import re
import sys

p = sys.argv[1]
src = open(p).read()

# Match either pristine security.py or the earlier visagate-fedora chmod patch.
pattern = re.compile(
    r"    tmp = LOCKOUT_STATE_FILE \+ \"\.tmp\"\n"
    r"    with open\(tmp, \"w\"\) as f:\n"
    r"        json\.dump\(state, f\)\n"
    r"    os\.replace\(tmp, LOCKOUT_STATE_FILE\)\n"
    r"(?:    #.*\n)*"
    r"    try:\n"
    r"(?:        .*\n)+?"
    r"    except (?:PermissionError|OSError):\n"
    r"        pass"
)
replacement = """    # state on tmpfs must survive a root-triggered enable: inside sticky 0o1777
    # /run/visagate, Linux fs.protected_regular blocks os.replace() across owners
    # when root created lockout.json and UID 1000 updates it at the lock screen.
    # Truncate in place under LOCKOUT_LOCK_FILE flock with 0o666 perms.
    try:
        os.chmod(LOCKOUT_DIR, 0o1777)
    except OSError:
        pass
    fd = os.open(LOCKOUT_STATE_FILE, os.O_CREAT | os.O_WRONLY | os.O_TRUNC, 0o666)
    with os.fdopen(fd, "w") as f:
        json.dump(state, f)
    try:
        for path in (LOCKOUT_STATE_FILE, LOCKOUT_LOCK_FILE):
            os.chmod(path, 0o666)
    except OSError:
        pass"""

new_src, count = pattern.subn(replacement, src, count=1)
assert count == 1, "lockout save block pattern missing"
new_src = new_src.replace(
    "fd = os.open(LOCKOUT_LOCK_FILE, os.O_CREAT | os.O_RDWR, 0o600)",
    "fd = os.open(LOCKOUT_LOCK_FILE, os.O_CREAT | os.O_RDWR, 0o666)",
)
open(p, "w").write(new_src)
print("re-applied lockout perms fix to", p)
PYEOF
  else
    echo "INFO: $SEC has an unexpected lockout-state form; leaving as-is" >&2
  fi
fi

# 2b. pin.json permission guard (non-root lockscreen PAM calls config.load()
#     when /etc/visagate/pin.json exists as 0600 root:root)
if [ -n "$PKG_DIR" ] && [ -f "$PKG_DIR/config.py" ]; then
  CFG="$PKG_DIR/config.py"
  python3 - "$CFG" <<'PYEOF'
import sys

p = sys.argv[1]
src = open(p).read()
old = """    with open(PIN_FILE) as f:
        data = json.load(f)"""
new = """    try:
        with open(PIN_FILE) as f:
            data = json.load(f)
    except PermissionError:
        return {"pin_hash": None, "pin_salt": None}"""
# Patched already, with or without an explanatory comment inside the try.
if "    try:\n        with open(PIN_FILE) as f:" in src:
    sys.exit(0)
if old not in src:
    print(f"INFO: {p} has an unexpected _read_pin_file form; leaving as-is", file=sys.stderr)
    sys.exit(0)
open(p, "w").write(src.replace(old, new, 1))
print("applied pin.json non-root read guard to", p)
PYEOF
fi

# 3. state dir + file perms
install -d -m 1777 /run/visagate /var/log/visagate 2>/dev/null || true
chmod 1777 /run/visagate /var/log/visagate 2>/dev/null || true
chmod 0666 /run/visagate/lockout.json /run/visagate/lockout.lock 2>/dev/null || true

# 4. ASUS Zenbook A16 (UX3607OA) IR emitter sysfs permissions + boot safety off
if is_zenbook_a16; then
  for led in /sys/class/leds/ir:flash*; do
    if [ -f "$led/brightness" ]; then
      echo 0 > "$led/brightness" 2>/dev/null || true
      chgrp video "$led/brightness" 2>/dev/null || true
      chmod 0664 "$led/brightness" 2>/dev/null || true
    fi
  done
fi

echo "visagate-fixup done"
