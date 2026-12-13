# modules/ha-litter-robots.nix — "cycle the litter box" in Apple Home
#
# Two Litter-Robot 4s on the `litterrobot` integration (cloud):
#   PoopBot Deuce — area Master Bedroom
#   LR PoopBot    — area Living Room
#
# Each gets one script that starts a clean cycle. The scripts are exposed to
# HomeKit on the per-room bridges in modules/homeassistant.nix, where a script
# appears as a MOMENTARY switch: tap it, the cycle starts, the tile flips back
# off by itself.
#
# Why a script and never the vacuum entity
#
# HomeKit has no vacuum service. The bridge presents a vacuum as an on/off
# switch: on → vacuum.start, off → vacuum.stop. The litterrobot integration
# implements vacuum.stop as `set_power_status(False)`, which POWERS THE LITTER
# BOX OFF (litterrobot/vacuum.py, checked on 2026.12). So one "off" tap in
# Home, or "Hey Siri, turn off the litter box", would leave a box powered down
# with nobody noticing until it was full. A script has no off action. Do not
# add vacuum.*_litter_box to a HomeKit bridge.
#
# vacuum.start also powers the robot on first (set_power_status(True)) before
# start_cleaning, so a cycle from Home works even on a box someone turned off.
# The robot's own cat detection still interrupts a cycle if a cat steps in;
# nothing here overrides it.
#
# Declared as a Home Assistant package, like the other ha-*.nix modules. The
# scripts show in the UI (traces work) but are read-only there. Package
# scripts merge with the UI-authored scripts.yaml. The script ids are what
# the bridges reference, so renaming one means editing both files.

{ ... }:

let
  cycle = alias: vacuum: {
    inherit alias;
    description = "Starts a clean cycle. Declared in modules/ha-litter-robots.nix — edit there, not in the UI.";
    icon = "mdi:cat";
    # single: a second tap while the call is in flight is dropped, not queued.
    mode = "single";
    sequence = [
      {
        action = "vacuum.start";
        target.entity_id = vacuum;
      }
    ];
  };
in
{
  services.home-assistant.config.homeassistant.packages.litter_robots = {
    script = {
      cycle_master_bedroom_litter_box =
        cycle "Cycle Master Bedroom Litter Box" "vacuum.master_bedroom_poopbot_deuce_litter_box";
      cycle_living_room_litter_box =
        cycle "Cycle Living Room Litter Box" "vacuum.living_room_lr_poopbot_litter_box";
    };
  };
}
