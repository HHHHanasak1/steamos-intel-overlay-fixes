# steamos-intel-overlay-fixes

Patches for SteamOS game mode on Intel GPUs (xe driver). With HDR on, gamescope composites every frame of an HDR game,
and the performance overlay makes that more expensive. These patches let the game's image go to the display directly
and make the overlay cheap. Built and tested on the ONEXPLAYER 3 (Arc B390).

## Why

- gamescope scans out an HDR frame with more than one layer only when the display planes have full color management,
  which Intel's do not (still the case in gamescope 3.17.3). A blank placeholder layer for the Steam overlay is always
  there, so every HDR frame is composited, even with nothing shown above the game.
- mangoapp, the performance overlay, redraws for every game frame, and each new overlay image makes gamescope
  composite again.

## What the patches do

[gamescope](gamescope/) (for SteamOS gamescope 3.17.2):

1. Leave the blank placeholder out of HDR frames, so a game alone on screen is scanned out.
2. Ask for high GPU queue priority before falling back to regular (xe allows no more than high).
3. Put what is above an HDR game (overlay, quick access menu, notifications, cursor) on a second display plane, so the
   game itself is still scanned out.
4. Composite and scan out only the part of that plane that shows something.

[mangoapp](mangoapp/) (for MangoHud 8d76620f, the SteamOS mangohud package):

1. GPU power and temperature on integrated xe GPUs, which have no hwmon device.
2. Exit at once after an X error instead of hanging.
3. CPU power from the core power plane, so the GPU is not counted twice.
4. A SoC (package) power item.
5. Redraw at most 30 times a second (`MANGOAPP_MAX_HZ`, 0 = every frame). Statistics still count every frame.

## Results

Death Stranding 2, HDR, frame generation 3x, performance overlay shown:

| | stock | patched |
|---|---|---|
| gamescope GPU time | 39.7 ms/s | 3.6–4.1 ms/s |
| game's image to the refresh that shows it | 7.9 ms | 0.9 ms |

With the overlay hidden, the patched gamescope does not composite at all. In the Cyberpunk 2077 benchmark, the overlay
costs 1.5% instead of 7.3%.

## Install

On the ONEXPLAYER 3, [the fix pack](https://github.com/HHHHanasak1/onexplayer3-steamos-setup) installs both and falls
back to the stock binaries when SteamOS ships other package versions. The binaries in Releases match only the SteamOS
package versions named there; on other devices, build them yourself.

## Build

On the device, with rootless podman: [`gamescope/build.sh`](gamescope/build.sh) builds Valve's source package with
Valve's PKGBUILD plus the patches; [`mangoapp/build.sh`](mangoapp/build.sh) builds mangoapp the same way. The comments
at the top of each script list what they need.

## License

The patches are under the licenses of the projects they change: gamescope BSD-2-Clause, MangoHud MIT.
