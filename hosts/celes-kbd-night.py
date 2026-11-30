"""Swap the keyboard between its day and night colour by screen brightness.

Usage: celes-kbd-night.py THRESHOLD_PERCENT DAY_RRGGBB NIGHT_RRGGBB
See "Keyboard night mode" in hosts/celes.nix for the why.
"""
import sys

from gi.repository import Gio, GLib

THRESHOLD = int(sys.argv[1])
DAY, NIGHT = (tuple(bytes.fromhex(a)) for a in sys.argv[2:4])
EFFECT = "(uu(yyy)(yyy)ss)"
STATIC = 0

ASUSD = "xyz.ljones.Asusd"
AURA = "xyz.ljones.Aura"
AURA_ROOT = "/xyz/ljones/aura"
SCREEN = "org.kde.ScreenBrightness"
SCREEN_ROOT = "/org/kde/ScreenBrightness"
PROPS = "org.freedesktop.DBus.Properties"

session = Gio.bus_get_sync(Gio.BusType.SESSION)
system = Gio.bus_get_sync(Gio.BusType.SYSTEM)


def call(bus, name, path, iface, method, args=None):
    return bus.call_sync(name, path, iface, method, args, None,
                         Gio.DBusCallFlags.NO_AUTO_START, 5000, None).unpack()


def get(bus, name, path, iface, prop):
    return call(bus, name, path, PROPS, "Get", GLib.Variant("(ss)", (iface, prop)))[0]


def set_aura(path, prop, value):
    call(system, ASUSD, path, PROPS, "Set", GLib.Variant("(ssv)", (AURA, prop, value)))


def wanted_colour():
    """None when the built-in screen is off (lid closed): leave things alone."""
    for display in get(session, SCREEN, SCREEN_ROOT, SCREEN, "DisplaysDBusNames"):
        path, iface = f"{SCREEN_ROOT}/{display}", f"{SCREEN}.Display"
        if get(session, SCREEN, path, iface, "IsInternal"):
            value = get(session, SCREEN, path, iface, "Brightness")
            maximum = get(session, SCREEN, path, iface, "MaxBrightness")
            if maximum <= 0:
                return None
            # Rounded as Plasma's slider shows it: what reads 25% counts as 25%.
            return NIGHT if round(value * 100 / maximum) <= THRESHOLD else DAY
    return None


def keyboard_path():
    """The path carries the USB address (19b6_3_4), which can change."""
    xml = call(system, ASUSD, AURA_ROOT, "org.freedesktop.DBus.Introspectable", "Introspect")[0]
    for node in Gio.DBusNodeInfo.new_for_xml(xml).nodes:
        if node.path.startswith("19b6"):
            return f"{AURA_ROOT}/{node.path}"
    return None


# At start, adopt whatever static colour is set, so that a colour changed in
# Nix takes effect. After that, one picked by hand is left alone.
adopt = True


def reconcile():
    global adopt
    want, path = wanted_colour(), keyboard_path()
    if want is None or path is None:
        return
    mode, zone, colour1, colour2, speed, direction = get(system, ASUSD, path, AURA, "LedModeData")
    if mode != STATIC or not (adopt or colour1 in (DAY, NIGHT)):
        return
    if colour1 != want:
        level = get(system, ASUSD, path, AURA, "Brightness")
        if level == 0:
            return  # a colour write would switch the keys on; their next change retries
        # asusd re-applies its saved level with a colour, and misses Plasma's changes.
        set_aura(path, "Brightness", GLib.Variant("u", level))
        effect = (mode, zone, want, colour2, speed, direction)
        set_aura(path, "LedModeData", GLib.Variant(EFFECT, effect))
        print("night" if want == NIGHT else "day", flush=True)
    adopt = False


pending = 0


def schedule(delay_ms=300):
    """Debounce: dragging the brightness slider emits a burst of signals."""
    global pending
    if pending:
        GLib.source_remove(pending)
    pending = GLib.timeout_add(delay_ms, run)


def run():
    global pending
    pending = 0
    try:
        reconcile()
    except GLib.Error as e:
        if any(e.matches(Gio.DBusError.quark(), code) for code in
               (Gio.DBusError.SERVICE_UNKNOWN, Gio.DBusError.NAME_HAS_NO_OWNER)):
            print(f"waiting: {e.message}", flush=True)  # its arrival reschedules us
        else:
            print(f"retrying in 5s: {e.message}", file=sys.stderr, flush=True)
            schedule(5000)
    return GLib.SOURCE_REMOVE


for bus, name in ((session, SCREEN), (system, ASUSD)):
    # Every signal of that peer. PowerDevil also owns the keyboard level, so
    # this covers keys being switched back on. Reconciling is idempotent.
    bus.signal_subscribe(name, None, None, None, None, Gio.DBusSignalFlags.NONE,
                         lambda *_: schedule())
    Gio.bus_watch_name_on_connection(bus, name, Gio.BusNameWatcherFlags.NONE,
                                     lambda *_: schedule(), None)
schedule()
GLib.MainLoop().run()
