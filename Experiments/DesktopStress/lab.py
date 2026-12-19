"""Local access to the isolated QA environment. No discovery or trust prompts."""
import ipaddress
import json
import os
from pathlib import Path
import re
import subprocess
import uuid

BUNDLE = "dev.maccompanion.physicalqa.switch255"


def require(value, message):
    if not value:
        raise RuntimeError(message)


class Lab:
    def __init__(self, directory):
        os.umask(0o077)
        self.root = Path(directory).resolve()
        require(not self.root.is_relative_to(Path(__file__).resolve().parents[2]), "Private directory required")
        require(self.root.stat().st_uid == os.getuid() and self.root.stat().st_mode & 0o077 == 0, "Private directory required")
        cfg = self.settings = json.loads((self.root / "lab.json").read_bytes())
        self.guest = Path(cfg["access"])
        self.sample = (self.root / "guest-dir").read_text().strip()
        require(re.fullmatch(r"/private/tmp/desktop-pressure\.[a-zA-Z0-9]+", self.sample), "Invalid guest folder")
        self.dest = cfg["device"]
        self.ssh, self.screen = cfg["ports"]
        require(49000 < self.ssh < 65000 and 49000 < self.screen < 65000 and self.ssh != self.screen, "Invalid ports")
        self.host, self.ip, self.up = (cfg[k] for k in ("host", "guest", "upstream"))
        for address in (self.host, self.ip, self.up):
            require(ipaddress.IPv4Address(address).is_private, "Private lab only")
        fields = [word for line in (self.guest / "qa-host").read_text().splitlines()
                  if not line.lstrip().startswith("#") for word in line.split()]
        require(len(fields) == 3 and fields[:2] == [self.ip, "ssh-ed25519"], "Missing pinned guest")
        self.pin = " ".join(fields[1:])
        require((self.guest / "ip").read_text().strip() == self.ip, "Unexpected guest")
        require(re.fullmatch("[a-z][a-z0-9]+", cfg["user"]), "Invalid disposable username")

    def guest_command(self, command):
        return ["bash", str(self.guest / "guest.sh"), command]

    def usb(self, *args, seconds=18, **kw):
        return subprocess.run(["xcrun", "devicectl", *args, "--timeout", str(seconds)],
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                              timeout=seconds + 5, **kw)

    def check_device(self):
        path = self.root / "current.json"
        self.usb("list", "devices", "--json-output", str(path), check=True)
        found = [o for o in json.loads(path.read_bytes())["result"]["devices"] if o["identifier"] == self.dest]
        require(len(found) == 1, "Missing QA phone")
        hw, conn = found[0]["hardwareProperties"], found[0]["connectionProperties"]
        require(hw["udid"] == self.settings["udid"] and hw["marketingName"] == "iPhone 17 Pro Max"
                and conn["transportType"] == "wired" and conn["pairingState"] == "paired", "USB device mismatch")

    def copy(self, direction, local, name):
        device, host = "tmp/" + name, str(local)
        source, dest = (device, host) if direction == "from" else (host, device)
        return self.usb("device", "copy", direction, "--device", self.dest, "--domain-type", "appDataContainer",
                        "--domain-identifier", BUNDLE, "--source", source, "--destination", dest).returncode == 0

    def route(self, phone):
        cfg = self.settings
        subnet = ipaddress.IPv4Network(cfg["subnet"])
        require(ipaddress.IPv4Address(phone) in subnet and ipaddress.IPv4Address(self.host) in subnet
                and phone != self.host and phone == cfg["phone"], "Unexpected Wi-Fi device")
        for addr, name in ((phone, cfg["interface"]), (self.ip, cfg["bridge"])):
            route = subprocess.check_output(["route", "-n", "get", addr], text=True, timeout=5)
            require(any(s.strip() == "interface: " + name for s in route.splitlines()), "Route changed")
        require(subprocess.check_output(["ipconfig","getifaddr",cfg["interface"]],text=True,timeout=3).strip() == self.host,
                "Host address changed")

    def deliver(self, case):
        # devicectl can report a missing file after the receiver has already
        # consumed and removed it. Never duplicate the login. Inspect events.
        path = self.root / "input.tmp"
        content = [self.host, self.pin, (self.guest / "login").read_text(), str(case.count), case.mode,
                   str(self.screen), str(self.ssh), self.sample + "/sample", self.settings["user"],
                   str(uuid.uuid5(uuid.UUID(self.settings["record"]), "alternate")) if case.other else self.settings["record"],
                   str(case.seconds), "end"]
        require(not any("\n" in field for field in content), "Malformed lab input")
        with path.open("x") as f:
            f.write("\n".join(content))
        try:
            return self.copy("to", path, "run.txt")
        finally:
            path.unlink(missing_ok=True)
