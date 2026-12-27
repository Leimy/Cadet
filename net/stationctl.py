"""Compatibility for the older Drawterm test clients. The owner runs in Fennel."""
import json
from pathlib import Path
import shlex
import subprocess


def command(host, action):
    if isinstance(host, Path):
        return ["./fnl", "net/resident.fnl", action, "--root", str(host)]
    return ["ssh", "-4", "-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "--", host,
            'cd "$HOME/.cadet-station/runtime" && build/policy/host-fnl net/resident.fnl ' + shlex.quote(action)]


def manage(host, action):
    return json.loads(subprocess.check_output(command(host, action), timeout=35))


def start(host, cpus, accel, portable):
    args = ["./fnl", "net/stationctl.fnl", "start", host, "--cpus", str(cpus), "--accel", accel]
    return json.loads(subprocess.check_output(args + (["--portable"] if portable else []), timeout=200))
