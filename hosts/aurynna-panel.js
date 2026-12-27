// aurynna's panels, macOS-shaped (see hosts/aurynna-plasma.nix): a menu bar on
// top and a dock at the bottom. Run by modules/desktop/plasma.nix at every
// login (desktop.panelScriptEveryLogin), for each account in desktop.users.
// Throwing makes the service retry.
//
// Each panel is built once and marked (the `aurynnaLayout` key in its own
// config). While any marked panel exists the layout is left alone, so what
// Heather changes by hand stays, even a dock she moves or removes. Only when
// none is left, as after a Global Theme replaced the whole layout
// (2026-12-12), is it built again. To rebuild everyone's, bump `layout` below.
const layout = "1";

const marked = p => {
    p.currentConfigGroup = [];
    return String(p.readConfig("aurynnaLayout", "")) === layout;
};
const mark = p => {
    p.currentConfigGroup = [];
    p.writeConfig("aurynnaLayout", layout);
};
const hasKickoff = p => p.widgets("org.kde.plasma.kickoff").length > 0;

// Wait for Plasma's own first-login panel. The service starts as soon as
// plasmashell is on D-Bus, before that panel exists; building then made a
// second bottom panel, and Plasma's default one landed over the dock
// (heather, 2026-12-12). Throwing retries in 5 s.
if (!panels().some(p => marked(p) || hasKickoff(p))) {
    throw new Error("Plasma has not laid out its default panel yet");
}

// Built and still there: nothing to repair. (The wallpaper below still runs.)
const intact = panels().some(marked);

// A panel already built by this script first, then any other at that edge.
const panelAt = where =>
    panels().find(p => p.location === where && marked(p)) ||
    panels().find(p => p.location === where) || (() => {
        const p = new Panel;
        p.location = where;
        return p;
    })();

// The menu bar: launcher (where the Apple menu is), the focused app's menus,
// then the tray and clock at the right. Full width, never hides.
const top = intact ? null : panelAt("top");
if (top && !marked(top)) {
    top.widgets().forEach(w => w.remove());
    top.height = 28;
    top.floating = false;
    top.lengthMode = "fill";
    top.hiding = "none";
    top.addWidget("org.kde.plasma.kickoff");
    top.addWidget("org.kde.plasma.appmenu");
    const spacer = top.addWidget("org.kde.plasma.panelspacer");
    spacer.currentConfigGroup = ["General"];
    spacer.writeConfig("expanding", true);
    top.addWidget("org.kde.plasma.systemtray");
    top.addWidget("org.kde.plasma.digitalclock");
    mark(top);
}

// The dock. A bottom panel Plasma made at first login is rebuilt into it
// (Breeze's layout has one; WhiteSur's, the default now, has only a top one):
// Application Dashboard (Launchpad), pinned apps that also show what is open,
// and the Trash. Centred, as wide as its icons, floating; windows stop at it
// rather than going under, as with macOS's dock when it is not hidden.
const dock = intact ? null : panelAt("bottom");
if (dock && !marked(dock)) {
    dock.widgets().forEach(w => w.remove());
    dock.height = 56;
    dock.floating = true;
    dock.lengthMode = "fit";
    dock.alignment = "center";
    dock.hiding = "none";
    dock.addWidget("org.kde.plasma.kickerdash");
    const tasks = dock.addWidget("org.kde.plasma.icontasks");
    tasks.currentConfigGroup = ["General"];
    tasks.writeConfig("launchers", [
        "applications:org.kde.dolphin.desktop",
        "applications:firefox.desktop",
        "applications:steam.desktop",
        "applications:discord.desktop",
        "applications:net.lutris.Lutris.desktop",
        "applications:systemsettings.desktop",
    ]);
    dock.addWidget("org.kde.plasma.trash");
    mark(dock);
}

// Plasma's default panel left beside the dock by that race: unmarked, at the
// bottom, with a Kickoff in it. The dock has no Kickoff, so this never matches
// the dock itself.
if (!intact) {
    panels()
        .filter(p => p.location === "bottom" && !marked(p) && hasKickoff(p))
        .forEach(p => p.remove());
}

// WhiteSur's wallpaper, once per desktop; a wallpaper chosen later stays.
desktops().forEach(desktop => {
    desktop.currentConfigGroup = [];
    if (String(desktop.readConfig("aurynnaWallpaper", "")) === layout) {
        return;
    }
    desktop.wallpaperPlugin = "org.kde.image";
    desktop.currentConfigGroup = ["Wallpaper", "org.kde.image", "General"];
    desktop.writeConfig("Image", "file:///run/current-system/sw/share/wallpapers/WhiteSur");
    desktop.currentConfigGroup = [];
    desktop.writeConfig("aurynnaWallpaper", layout);
});
