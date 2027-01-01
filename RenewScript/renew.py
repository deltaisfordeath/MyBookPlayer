#!/usr/bin/python3
"""Rebuilds MyBookPlayer and reinstalls it over Wi-Fi before the free 7-day signing runs out.

  python3 renew.py              renew now (asks which iPhones the first time)
  python3 renew.py --schedule   check twice a day, and renew when 3 days or fewer are left
  python3 renew.py --status     show when each iPhone's copy expires
  python3 renew.py --choose     pick the iPhones again
  python3 renew.py --unschedule stop checking

The app is updated in place, so books, places and history stay. Runs on the Python that comes with Xcode.
"""
import argparse
import json
import os
import plistlib
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
from datetime import timezone
from pathlib import Path

BUNDLE_ID = "com.kenny.myplace.k7m2x9"
APP = "MyBookPlayer"
LABEL = "com.kenny.mybookplayer.renew"
DAY = 24 * 60 * 60
RENEW_WITHIN = 3 * DAY          # leaves several tries if a phone is away from home
GOOD_FOR = 5 * DAY              # a build with at least this long left can go to a phone that missed out

HERE = Path(__file__).resolve()
HOME = Path.home()
PROJECT = HERE.parent.parent / "iPhoneApp" / f"{APP}.xcodeproj"
SUPPORT = HOME / "Library/Application Support/MyBookPlayer Renew"
STATE = SUPPORT / "state.json"
BUILD = HOME / "Library/Caches/MyBookPlayer Renew"
PRODUCT = BUILD / f"Build/Products/Debug-iphoneos/{APP}.app"
AGENT = HOME / f"Library/LaunchAgents/{LABEL}.plist"
# Xcode 16 moved these; older versions use the second place.
PROFILE_FOLDERS = [HOME / "Library/Developer/Xcode/UserData/Provisioning Profiles",
                   HOME / "Library/MobileDevice/Provisioning Profiles"]


class Problem(Exception):
    pass


def run(*command, **options):
    return subprocess.run([str(c) for c in command], capture_output=True, text=True, **options)


def has_phone_tools(folder):
    return (Path(folder) / "usr/bin/devicectl").exists()


def use_full_xcode():
    """Terminal can be set to Apple's small Command Line Tools, which can't build for or reach an iPhone.
    This points the script at the full Xcode without changing the Mac's own setting."""
    current = os.environ.get("DEVELOPER_DIR") or run("xcode-select", "-p").stdout.strip()
    if current and has_phone_tools(current):
        return
    apps = [Path("/Applications/Xcode.app")] + sorted(Path("/Applications").glob("Xcode*.app"), reverse=True)
    found = run("mdfind", "kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'").stdout.splitlines()
    for app in apps + [Path(line) for line in found]:
        if has_phone_tools(app / "Contents/Developer"):
            os.environ["DEVELOPER_DIR"] = str(app / "Contents/Developer")
            return
    raise Problem("Couldn't find Xcode on this Mac. Open Xcode once to finish its setup, then try again.")


def notify(text):
    script = f"display notification {json.dumps(text, ensure_ascii=False)} with title {json.dumps(APP)}"
    run("osascript", "-e", script)


def load_state():
    try:
        return json.loads(STATE.read_text())
    except (OSError, ValueError):
        return {"phones": []}


def save_state(state):
    SUPPORT.mkdir(parents=True, exist_ok=True)
    temp = STATE.with_suffix(".tmp")
    temp.write_text(json.dumps(state, indent=2))
    temp.replace(STATE)


def when(moment):
    return time.strftime("%A %B %d, %I:%M %p", time.localtime(moment)).replace(" 0", " ")


# ---------- signing profiles ----------

def read_profile(path):
    """(app id, expiry time) from a provisioning profile, or None if it can't be read."""
    out = subprocess.run(["security", "cms", "-D", "-i", str(path)], capture_output=True).stdout
    try:
        profile = plistlib.loads(out)
        app = profile["Entitlements"]["application-identifier"].split(".", 1)[1]
        return app, profile["ExpirationDate"].replace(tzinfo=timezone.utc).timestamp()
    except Exception:       # damaged or unfamiliar files come in many forms, and none of them are ours
        return None


def set_aside_profiles():
    """Moves this app's saved profiles away, so Xcode has to get a new one with a full 7 days.
    Profiles for other apps aren't touched. Returns what moved, so it can be undone."""
    moved = []
    aside = SUPPORT / "old profiles"
    for folder in PROFILE_FOLDERS:
        for path in sorted(folder.glob("*.mobileprovision")) if folder.is_dir() else []:
            found = read_profile(path)
            if found and found[0] == BUNDLE_ID:
                aside.mkdir(parents=True, exist_ok=True)
                target = aside / path.name
                shutil.move(str(path), str(target))
                moved.append((target, path))
    return moved


def put_back(moved):
    for target, original in moved:
        if target.exists() and not original.exists():
            shutil.move(str(target), str(original))


def built_expiry():
    """When the last build stops working, or 0 if there isn't one."""
    profile = PRODUCT / "embedded.mobileprovision"
    found = read_profile(profile) if profile.exists() else None
    return found[1] if found else 0


# ---------- building and installing ----------

def build():
    if not PROJECT.exists():
        raise Problem(f"Can't find {PROJECT}. Keep this script in the RenewScript folder of the project.")
    print("Building with a new 7-day profile. This can take a few minutes...", flush=True)
    moved = set_aside_profiles()
    shutil.rmtree(PRODUCT, ignore_errors=True)
    for attempt in range(3):
        done = run("xcodebuild", "-project", PROJECT, "-scheme", APP, "-configuration", "Debug",
                   "-destination", "generic/platform=iOS", "-derivedDataPath", BUILD,
                   "-allowProvisioningUpdates", "build")
        output = done.stdout + done.stderr
        # Xcode sometimes asks Apple for the new profile, then looks for the file before it has been saved.
        # Building again from a clean start picks it up.
        waiting = any("input file cannot be found" in line and ".mobileprovision" in line for line in output.splitlines())
        if done.returncode == 0 or not waiting or attempt == 2:
            break
        print("Xcode is still fetching the new profile. Trying again...", flush=True)
        shutil.rmtree(BUILD, ignore_errors=True)
        time.sleep(10)
    if done.returncode or not PRODUCT.exists():
        put_back(moved)
        errors = [line for line in output.splitlines() if "error:" in line] or output.splitlines()[-8:]
        hint = ""
        if any(word in output for word in ("No Accounts", "No profiles for", "session has expired", "Unable to log in")):
            hint = ("\nXcode may have signed you out. Open Xcode > Settings > Accounts, sign in again, "
                    "then press Run once from Xcode.")
        if waiting:
            hint = ("\nXcode didn't save the new signing profile. Quit Xcode completely, wait a minute, "
                    "and run this again.")
        raise Problem("The build failed, so the app on your phone wasn't changed.\n" + "\n".join(dict.fromkeys(errors)) + hint)
    expiry = built_expiry()
    if expiry < time.time() + GOOD_FOR:
        put_back(moved)
        raise Problem("Xcode reused an old signing profile, so nothing was installed. Press Run once from Xcode, then try again.")
    return expiry


def paired_phones():
    with tempfile.TemporaryDirectory() as folder:
        answer = Path(folder) / "devices.json"
        done = run("xcrun", "devicectl", "list", "devices", "--json-output", answer)
        try:
            devices = json.loads(answer.read_text())["result"]["devices"]
        except (OSError, ValueError, KeyError, TypeError):
            raise Problem("Couldn't get the list of iPhones from Xcode.\n" + done.stderr.strip()[-400:])
    phones = []
    for device in devices:
        kind = device.get("hardwareProperties", {}).get("deviceType")
        paired = device.get("connectionProperties", {}).get("pairingState") == "paired"
        if kind in ("iPhone", "iPad") and paired:
            phones.append({"id": device["identifier"],
                           "name": device.get("deviceProperties", {}).get("name") or kind})
    return phones


def choose_phones(state):
    found = paired_phones()
    if not found:
        raise Problem("No paired iPhones found. Plug yours in and press Run from Xcode once, then try again.")
    known = {phone["id"]: phone for phone in state["phones"]}
    chosen = []
    for phone in found:
        answer = input(f"Keep {APP} renewed on {phone['name']}? [Y/n] ").strip().lower()
        if answer in ("", "y", "yes"):
            chosen.append({**phone, "expires": known.get(phone["id"], {}).get("expires", 0)})
    if not chosen:
        raise Problem("No iPhones chosen.")
    state["phones"] = chosen
    save_state(state)


def install(phone):
    for attempt in range(3):
        done = run("xcrun", "devicectl", "device", "install", "app", "--device", phone["id"], PRODUCT)
        if done.returncode == 0:
            return True
        if attempt < 2:
            time.sleep(15)      # Wi-Fi connections often need a moment to wake up
    print("  " + "\n  ".join((done.stderr or done.stdout).strip().splitlines()[-4:]))
    return False


def is_due(phone):
    return phone.get("expires", 0) - time.time() <= RENEW_WITHIN


def renew(scheduled):
    state = load_state()
    if not state["phones"]:
        choose_phones(state)
    phones = [p for p in state["phones"] if is_due(p)] if scheduled else state["phones"]
    if not phones:
        print("Nothing is due yet.")
        return
    expiry = built_expiry()
    if not scheduled or expiry < time.time() + GOOD_FOR:
        expiry = build()
    missed = []
    for phone in phones:
        print(f"Installing on {phone['name']}...", flush=True)
        if install(phone):
            phone["expires"] = expiry
            save_state(state)
            print(f"  Done. Good until {when(expiry)}.")
        else:
            missed.append(phone)
    if missed:
        names = " and ".join(p["name"] for p in missed)
        left = min(p.get("expires", 0) for p in missed)
        until = f" Its copy works until {when(left)}." if left > time.time() else ""
        raise Problem(f"Couldn't reach {names}. Check that it's on the same Wi-Fi as this Mac.{until}")
    notify(f"Renewed until {when(expiry)}")


def status():
    state = load_state()
    if not state["phones"]:
        print("Not set up yet. Run: python3 renew.py")
    for phone in state["phones"]:
        expires = phone.get("expires", 0)
        if not expires:
            print(f"{phone['name']}: not renewed by this script yet")
        else:
            print(f"{phone['name']}: {'expired' if expires < time.time() else 'good until'} {when(expires)}")
    print("Automatic checks are " + ("on." if AGENT.exists() else "off."))


# ---------- the schedule ----------

def schedule():
    """macOS keeps background jobs out of Documents, and away from Xcode's sign-in. So the background job only
    reads this script's own notes, and opens a Terminal window to do the work when something is due."""
    if not load_state()["phones"]:
        raise Problem("Run python3 renew.py once first, to choose your iPhones and check that it works.")
    SUPPORT.mkdir(parents=True, exist_ok=True)
    checker = SUPPORT / "renew.py"
    shutil.copyfile(HERE, checker)
    command = SUPPORT / "Renew MyBookPlayer.command"
    command.write_text(f"#!/bin/bash\n/usr/bin/python3 {shlex.quote(str(HERE))} --scheduled\n")
    command.chmod(0o755)
    AGENT.parent.mkdir(parents=True, exist_ok=True)
    with AGENT.open("wb") as file:
        plistlib.dump({
            "Label": LABEL,
            "ProgramArguments": ["/usr/bin/python3", str(checker), "--check"],
            # If the Mac is asleep at these times, it runs when it next wakes up.
            "StartCalendarInterval": [{"Hour": 9, "Minute": 10}, {"Hour": 20, "Minute": 10}],
        }, file)
    who = f"gui/{os.getuid()}"
    run("launchctl", "bootout", f"{who}/{LABEL}")
    done = run("launchctl", "bootstrap", who, AGENT)
    if done.returncode:
        AGENT.unlink()
        raise Problem("macOS didn't accept the schedule. " + done.stderr.strip())
    print("Automatic renewal is on. It checks at 9:10 AM and 8:10 PM, and opens a Terminal window when a renewal is due.")


def unschedule():
    run("launchctl", "bootout", f"gui/{os.getuid()}/{LABEL}")
    if AGENT.exists():
        AGENT.unlink()
    print("Automatic renewal is off.")


def check():
    if any(is_due(phone) for phone in load_state()["phones"]):
        run("open", "-a", "Terminal", SUPPORT / "Renew MyBookPlayer.command")


def main():
    parser = argparse.ArgumentParser(description=f"Keep {APP} from expiring.")
    group = parser.add_mutually_exclusive_group()
    for name, text in [("schedule", "renew automatically"), ("unschedule", "stop renewing automatically"),
                       ("status", "show when each copy expires"), ("choose", "pick the iPhones again")]:
        group.add_argument("--" + name, action="store_true", help=text)
    group.add_argument("--scheduled", action="store_true", help=argparse.SUPPRESS)
    group.add_argument("--check", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    try:
        if args.schedule:
            schedule()
        elif args.unschedule:
            unschedule()
        elif args.status:
            status()
        elif args.check:
            check()
        elif args.choose:
            use_full_xcode()
            choose_phones(load_state())
        else:
            use_full_xcode()
            renew(args.scheduled)
    except Problem as problem:
        print(f"\nProblem: {problem}")
        if args.scheduled:
            notify(str(problem).splitlines()[0])
        sys.exit(1)
    except KeyboardInterrupt:
        sys.exit(130)


if __name__ == "__main__":
    main()
