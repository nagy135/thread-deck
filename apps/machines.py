#!/usr/bin/env python3
"""Shows how the machines on your tailnet are doing.

Reads load, memory and storage of this Mac and every online Linux machine and
Mac on the tailnet over SSH, writes one HTML page and prints JSON that says what
to show. It changes nothing on the machines.

Machines that need another SSH user, address or port go in
~/.config/thread-deck/machines.json, by their Tailscale name:
{"server": "admin@server.example.ts.net", "pi": "ssh://root@pi.example.ts.net:22222"}
"""

import concurrent.futures
import datetime
import html
import json
import os
import pathlib
import re
import shutil
import subprocess
import tempfile

SETTINGS = pathlib.Path.home() / ".config/thread-deck/machines.json"
GIB = 1024**3

PROBE = r"""
PATH=$PATH:/usr/bin:/bin:/usr/sbin:/sbin
export LC_ALL=C
if [ "$(uname)" = Darwin ]; then
  echo "cores $(sysctl -n hw.ncpu)"
  echo "load $(sysctl -n vm.loadavg)"
  echo "memory $(sysctl -n hw.memsize)"
  echo "page $(sysctl -n hw.pagesize)"
  echo "swap $(sysctl -n vm.swapusage)"
  vm_stat
  df -kP /System/Volumes/Data | awk 'NR > 1 { print "disk", $2, $3, $4 }'
  boot=$(sysctl -n kern.boottime | sed 's/^{ sec = \([0-9]*\).*/\1/')
  echo "up $(($(date +%s) - boot))"
  echo "idle $(iostat -n 0 -c 2 -w 2 | tail -n 1 | cut -c7-9)"
else
  echo "cores $(nproc)"
  echo "load $(cat /proc/loadavg)"
  grep -E '^(Mem(Total|Available)|Swap(Total|Free)):' /proc/meminfo
  # Only local disks. A lost network share would block here.
  df -kP / $(awk '$1 ~ "^/dev/" { print $2 }' /proc/mounts) 2>/dev/null |
    awk 'NR > 1 { print "disk", $2, $3, $4 }'
  echo "up $(cat /proc/uptime)"
  [ ! -r /sys/class/thermal/thermal_zone0/temp ] ||
    echo "temperature $(cat /sys/class/thermal/thermal_zone0/temp)"
  head -n 1 /proc/stat
  sleep 2
  head -n 1 /proc/stat
fi
"""


def parse(text):
    """Turns the probe's lines into figures. Sizes are in bytes, shares go from 0 to 1."""
    values, disks, counters = {}, [], []
    for line in text.splitlines():
        # Lines are `name 1 2 3`, or `Name with spaces: 1` from the system's own reports.
        name, _, rest = line.partition(":" if ":" in line else " ")
        numbers = [float(n) for n in re.findall(r"\d+(?:\.\d+)?", rest)]
        if name == "disk":
            disks.append(numbers)
        elif name == "cpu":
            counters.append(numbers[:8])
        else:
            values[name] = numbers

    def value(name, default=None):
        return values[name][0] if values.get(name) else default

    cores, load = int(value("cores")), values["load"][:3]
    # A machine can mount many volumes. The largest one holds its data.
    size, used, free = max(disks)
    result = {"cores": cores, "load": load, "up": value("up"), "disk_free": free * 1024}
    if "MemTotal" in values:
        result["memory_total"] = value("MemTotal") * 1024
        result["memory_used"] = (value("MemTotal") - value("MemAvailable")) * 1024
        result["swap"] = (value("SwapTotal", 0) - value("SwapFree", 0)) * 1024
        # Some space is reserved for root, so used and free don't add up to the size.
        result["disk"] = used / (used + free)
        spent = [b - a for a, b in zip(*counters)]
        # Waiting for a disk is idle time.
        result["cpu"] = 1 - (spent[3] + spent[4]) / max(1, sum(spent))
    else:
        pages = (
            value("Anonymous pages") - value("Pages purgeable", 0)
            + value("Pages wired down") + value("Pages occupied by compressor")
        )
        result["memory_total"] = value("memory")
        result["memory_used"] = pages * value("page")
        result["swap"] = values["swap"][1] * 1024**2
        # Volumes on a Mac share one pool, so what others use is taken as well.
        result["disk"] = 1 - free / size
        result["cpu"] = 1 - value("idle") / 100
    result["memory"] = result["memory_used"] / result["memory_total"]
    if value("temperature") is not None:
        result["temperature"] = value("temperature") / 1000
    # A short spike is no reason to worry. Five minutes of too much work is.
    result["overloaded"] = load[0] > cores and load[1] > cores
    result["memory_low"] = result["memory"] >= 0.9
    result["disk_low"] = result["disk"] >= 0.85
    return result


def tailnet():
    """This Mac, then the others by name with offline ones last. Phones and Windows are left out."""
    known = ["/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale",
             "/Applications/Tailscale.app/Contents/MacOS/Tailscale"]
    command = shutil.which("tailscale") or next((p for p in known if os.access(p, os.X_OK)), None)
    if not command:
        raise RuntimeError("The tailscale command was not found.")
    output = subprocess.run([command, "status", "--json"], capture_output=True, text=True, timeout=10)
    status = json.loads(output.stdout)
    if status["BackendState"] != "Running":
        raise RuntimeError("Tailscale is off.")
    machines = []
    for node in [status["Self"], *(status.get("Peer") or {}).values()]:
        if node["OS"] not in ("linux", "macOS") or not node["DNSName"]:
            continue
        local = node is status["Self"]
        machines.append({
            "name": node["DNSName"].split(".")[0], "address": node["DNSName"].rstrip("."),
            "local": local, "online": local or node.get("Online", False), "seen": node.get("LastSeen", ""),
        })
    return sorted(machines, key=lambda m: (not m["local"], not m["online"], m["name"]))


def read(machine):
    if not machine["online"]:
        return
    command = ["/bin/sh", "-s"]
    if not machine["local"]:
        # Never ask for a password or accept an unknown host.
        command = ["ssh", "-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8",
                   "-o", "ClearAllForwardings=yes", "--", machine["address"], "sh -s"]
    try:
        result = subprocess.run(command, input=PROBE, capture_output=True, text=True, timeout=25)
        if result.returncode:
            lines = result.stderr.strip().splitlines()
            raise RuntimeError(lines[-1] if lines else "The connection ended.")
        machine["figures"] = parse(result.stdout)
    except subprocess.TimeoutExpired:
        machine["problem"] = "It did not answer in time."
    except RuntimeError as error:
        machine["problem"] = str(error)
    except (KeyError, IndexError, TypeError, ValueError):
        machine["problem"] = "It sent figures this script does not understand."


def size(value):
    value /= GIB
    return f"{value:.1f}".removesuffix(".0") if value < 20 else f"{value:.0f}"


def percent(share):
    return f"{share * 100:.0f}%"


def duration(seconds):
    hours = int(seconds // 3600)
    if hours < 1:
        return f"{int(seconds // 60)} min"
    return f"{hours} h" if hours < 48 else f"{hours // 24} days"


def offline(machine):
    try:
        seen = datetime.datetime.fromisoformat(machine["seen"][:19] + "+00:00")
        days = (datetime.datetime.now(datetime.timezone.utc) - seen).days
    except ValueError:
        return "Offline"
    # Tailscale reports the year 1 when it doesn't know.
    if days > 36500:
        return "Offline"
    if days < 1:
        return "Offline since today" if seen.astimezone().date() == datetime.date.today() else "Offline since yesterday"
    return f"Offline, last seen {days} {'day' if days == 1 else 'days'} ago"


def meter(share, note, warning, fill=None, mark=""):
    sign = f'<svg viewBox="0 0 12 11" role="img" aria-label="{warning}"><path d="M6 0 12 11H0Z"/></svg>' if warning else ""
    width = min(1, share if fill is None else fill) * 100
    return (f'<span class="m{" w" if warning else ""}"><span class="v"><b>{sign}{percent(share)}</b>'
            f'<span class="dim">{note}</span></span><span class="bar"><i style="width:{width:.1f}%"></i>{mark}</span></span>')


def row(machine):
    name = html.escape(machine["name"])
    if "figures" not in machine:
        text = f"No figures. {machine['problem']}" if machine["online"] else offline(machine)
        return f'<div class="r off"><span class="name">{name}</span><span class="note">{html.escape(text)}</span></div>'
    f = machine["figures"]
    share = f["load"][0] / f["cores"]
    facts = [
        ("CPU busy", percent(f["cpu"])),
        ("Load over 1, 5 and 15 min", "&ensp;".join(f"{x:.1f}" for x in f["load"])),
        ("Up", duration(f["up"])),
        ("Swap used", f"{size(f['swap'])} GiB"),
    ]
    if "temperature" in f:
        facts.insert(3, ("Temperature", f"{f['temperature']:.0f} °C"))
    return (
        f'<details><summary class="r"><span><span class="name">{name}</span>'
        f'<span class="dim">{f["cores"]} cores</span></span>'
        # The track ends at 150%, so that work beyond the cores still shows.
        + meter(share, f"{f['load'][0]:.1f} of {f['cores']}", f["overloaded"] and "Too much work",
                share / 1.5, '<u></u>')
        + meter(f["memory"], f"{size(f['memory_used'])} of {size(f['memory_total'])} GiB",
                f["memory_low"] and "Memory is low")
        + meter(f["disk"], f"{size(f['disk_free'])} GiB free", f["disk_low"] and "Storage is low")
        + '</summary><div class="facts">'
        + "".join(f'<span><span class="dim">{a}</span>{b}</span>' for a, b in facts)
        + "</div></details>"
    )


STYLE = """
:root{--ink:var(--foreground,#222);--dim:var(--muted-foreground,#777);--line:color-mix(in srgb,var(--ink) 13%,transparent);--track:color-mix(in srgb,var(--ink) 12%,transparent)}
*{box-sizing:border-box}body{margin:0;color:var(--ink);font:13px/1.4 -apple-system,BlinkMacSystemFont,sans-serif;font-variant-numeric:tabular-nums}
main{overflow-x:auto}main>div{min-width:620px}
.r{display:grid;grid-template-columns:128px 1fr 1fr 1fr;gap:28px;padding:13px 10px;align-items:start}
.h{padding:4px 10px 9px;font-size:12px;color:var(--dim)}details,.off{border-top:1px solid var(--line)}
summary{list-style:none;cursor:pointer;border-radius:8px}summary::-webkit-details-marker{display:none}
summary:hover{background:color-mix(in srgb,var(--ink) 4%,transparent)}summary:focus-visible{outline:2px solid var(--primary,#346bf1);outline-offset:-2px}
.name{display:block;font-size:14px;font-weight:600;overflow-wrap:anywhere}.dim{color:var(--dim);font-size:12px}.off .name,.note{color:var(--dim)}.note{grid-column:2/5}
.v{display:flex;justify-content:space-between;align-items:baseline;gap:8px;margin-bottom:7px}.v b{font-size:15px;font-weight:600}.v .dim{white-space:nowrap}
.bar{display:block;position:relative;height:6px;border-radius:3px;background:var(--track)}.bar i{position:absolute;inset:0 auto 0 0;border-radius:3px;background:var(--primary,#346bf1)}.w .bar i{background:var(--warning,#e08a00)}
.bar u{position:absolute;left:66.67%;top:-3px;bottom:-3px;width:1.5px;background:var(--ink);opacity:.55}
svg{width:12px;height:11px;fill:var(--warning,#e08a00);margin-right:5px;vertical-align:-1px}
.facts{display:flex;flex-wrap:wrap;gap:10px 28px;padding:2px 10px 16px 166px}.facts .dim{display:block}
.problem{margin:0 10px 12px}.foot{display:flex;justify-content:space-between;border-top:1px solid var(--line);padding:10px 10px 0;color:var(--dim);font-size:12px}
"""


def page(machines, problem):
    return (
        '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Machines</title>'
        f"<style>{STYLE}</style></head><body><main><div>"
        + (f'<p class="problem">{html.escape(problem)}</p>' if problem else "")
        + '<div class="r h"><span></span><span>Load, share of cores</span><span>Memory used</span><span>Storage used</span></div>'
        + "".join(map(row, machines))
        + '<div class="foot"><span>Click a machine for more</span><span>Line on load = all cores busy</span></div>'
        "</div></main></body></html>"
    )


def summary(machines, problem):
    parts = [problem] if problem else []
    fine = 0
    for machine in machines:
        name, f = machine["name"], machine.get("figures")
        if f is None:
            parts.append(f"{name} gave no figures: {machine['problem']}" if machine["online"] else f"{name} is offline.")
            continue
        fine += not (f["overloaded"] or f["memory_low"] or f["disk_low"])
        if f["overloaded"]:
            parts.append(f"{name} has more work than cores, with a load of {f['load'][0]:.1f} on {f['cores']}.")
        if f["memory_low"]:
            parts.append(f"{name} has used {percent(f['memory'])} of its memory.")
        if f["disk_low"]:
            parts.append(f"{name} has {size(f['disk_free'])} GiB of storage left.")
    if fine:
        parts.append(f"{fine} {'machine is' if fine == 1 else 'machines are'} fine.")
    return " ".join(parts)


def main():
    problem = None
    try:
        machines = tailnet()
    except (RuntimeError, OSError, KeyError, ValueError, subprocess.TimeoutExpired) as error:
        reason = str(error) if type(error) is RuntimeError else "Tailscale is not answering."
        problem = f"{reason} Only this Mac is shown."
        machines = [{"name": "This Mac", "local": True, "online": True}]
    addresses = json.loads(SETTINGS.read_text()) if SETTINGS.exists() else {}
    for machine in machines:
        machine["address"] = addresses.get(machine["name"], machine.get("address"))
    with concurrent.futures.ThreadPoolExecutor(16) as pool:
        list(pool.map(read, machines))
    # Private to this user, like all files made by mkstemp.
    handle, path = tempfile.mkstemp(prefix="machines-", suffix=".html")
    with os.fdopen(handle, "w", encoding="utf-8") as file:
        file.write(page(machines, problem))
    height = 80 + sum(64 if "figures" in m else 46 for m in machines) + (30 if problem else 0)
    print(json.dumps({"title": "Machines", "path": path, "height": height, "summary": summary(machines, problem)}))


if __name__ == "__main__":
    main()
