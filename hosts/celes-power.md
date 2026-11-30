# celes: battery power findings

Measured 2026-11-29 on kernel 7.3.6, NVIDIA 620.73.04 (open), BIOS GA403UI.311,
Plasma 6.8.3, power-saver profile.

## Idle draw

On battery, at the desktop, 120 Hz, HDR on, brightness 30%, Steam open.

| Setup | Draw |
|---|---|
| Keyboard light medium | 9.4 W |
| Keyboard light low (the battery default, `xdg/powerdevilrc`) | 8.0 W |
| Keyboard light off | 6.7 W |
| 60 Hz, keyboard medium | 9.0 W |
| 60 Hz, keyboard off | 6.5 W |
| Screen, keyboard and Slash off | about 3 W |

- The keyboard light was measured in lavender only.
- Slash: about 0.3 W in one trial, close to noise. HDR: not measured (the 4070
  was awake during that trial).
- Already right, nothing to gain: Wi-Fi power save, Wi-Fi and NVMe ASPM, audio
  and camera suspend.
- The first switch to 60 Hz was followed by a non-fatal amdgpu WARN
  (`map_index_from_stream`, from powerdevil's backlight write).

## Open: the 4070 wakes on battery

Decided 2026-11-29: leave it alone. Cost is roughly 5% of battery, estimated:
about 5 W (two noisy readings) for about 22 s per wake, against about 2,360 J
per 1% of charge.

**Symptom.** Every 2.5 to 3.5 minutes the card leaves D3cold for about 22 s.

**Cause.**

1. The EC raises query `0x3F`, then `0xB6`, at each wake.
2. The DSDT's `_QB6` runs `STPL` and then `Notify (NPCF, 0xC0)`.
3. The driver's `rm_acpi_nvpcf_notify` takes a power reference, which wakes the
   card, only to send `NV2080_NOTIFIERS_NVPCF_EVENTS` to listeners.
4. Nothing here is known to listen: the open source only defines and sends that
   event, and nvidia-powerd is not installed.

Steps 2–4 are from stack traces (two wakes, same path), the decompiled DSDT and
the driver source. **Inferred:** that `0xB6` marks each 1% of charge used. Two
wakes coincided with 47→46→45%. Not observed on AC.

**Not the cause.** No app. KWin holds `/dev/nvidia*` but is not in the call
path, so `KWIN_DRM_DEVICES` would not help with this.

**Fix options, none built.**

- Patch `nv_acpi_nvpcf_event` (`kernel-open/nvidia/nv-acpi.c`) to ignore the
  event while the card is runtime-suspended. **First check** that the driver
  rereads the NPCF limits at the next resume; if not, a game could start on
  stale power limits. The version assertion in `hosts/celes.nix` would cover it.
- Override the ACPI table to drop the `Notify` in `_QB6`. Avoid: it also drops
  the notice while the card is awake, and goes stale with a BIOS update.
- A [Razer Blade 14 thread](https://forums.developer.nvidia.com/t/nvidia-gpu-fails-to-power-off-prime-razer-blade-14-2022/250023)
  reportedly has the same path (search summary only, thread not read). No
  upstream fix was found.

## How to measure again

- Read `/sys/bus/pci/devices/0000:01:00.0/power/{runtime_status,runtime_active_time}`.
  Never `nvidia-smi` or `lspci`: they wake the card.
- **What woke it:** in a tracefs instance, set the filter on
  `events/rpm/rpm_resume` to `name == "0000:01:00.0"` and its trigger to
  `stacktrace if name == "0000:01:00.0"`. Use exact names and write the trigger
  once, with its filter: an unfiltered one fills with amdgpu calls in a second,
  and a second write fails with "File exists".
- **Which EC event:** `file drivers/acpi/ec.c format "Query(" +p` in
  `/proc/dynamic_debug/control`, then the kernel log. Turn it off with `-p`.
- **Battery draw:** BAT1 has no `power_now`; multiply `current_now` by
  `voltage_now`. The gauge averages, so allow at least 60 s to settle, change
  one thing at a time, repeat the baseline, and check the 4070 stayed asleep.
- Plasma dims the screen after 60 s idle on battery, and an open terminal
  session that is redrawing adds several watts. Both spoil a reading.
