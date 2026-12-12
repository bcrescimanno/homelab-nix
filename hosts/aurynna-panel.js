// aurynna's panels, macOS-shaped (see hosts/aurynna-plasma.nix): a menu bar on
// top and a dock at the bottom. Run by modules/desktop/plasma.nix once per
// version of this file, for each account in desktop.users. Throwing makes the
// service retry.
//
// Each panel is built once and marked (the `aurynnaLayout` key in its own
// config). A later version of this file leaves a marked panel alone, so what
// Heather changes by hand stays. To rebuild one, bump `layout` below.
const layout = "1";

const marked = p => {
    p.currentConfigGroup = [];
    return String(p.readConfig("aurynnaLayout", "")) === layout;
};
const mark = p => {
    p.currentConfigGroup = [];
    p.writeConfig("aurynnaLayout", layout);
};
const panelAt = where => panels().find(p => p.location === where) || (() => {
    const p = new Panel;
    p.location = where;
    return p;
})();

// The menu bar: launcher (where the Apple menu is), the focused app's menus,
// then the tray and clock at the right. Full width, never hides.
const top = panelAt("top");
if (!marked(top)) {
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

// The dock. On first login this is the panel Plasma made, which is rebuilt:
// Application Dashboard (Launchpad), pinned apps that also show what is open,
// and the Trash. Centred, as wide as its icons, floating; windows stop at it
// rather than going under, as with macOS's dock when it is not hidden.
const dock = panelAt("bottom");
if (!marked(dock)) {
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
