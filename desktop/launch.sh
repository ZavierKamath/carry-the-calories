#!/bin/sh
set -eu

# Only desktop and bar launches ask Hyprland for a notebook-sized surface. Keep
# terminal launches attached and never change compositor or session settings.
if [ "${1-}" = --compact ]; then
  shift
  if [ -n "${HYPRLAND_INSTANCE_SIGNATURE-}" ] && [ -n "${WAYLAND_DISPLAY-}" ]; then
    # Only fixed commands cross the Lua/shell boundary.
    case "${1-}" in
      '') cmd='exec ~/.local/bin/carry' ;;
      --dictate) cmd='exec ~/.local/bin/carry --dictate' ;;
      --recipe) cmd='exec ~/.local/bin/carry --recipe' ;;
      *) exit 2 ;;
    esac
    rules='{ float = true, center = true, size = { 460, 620 } }'
    if [ "$(hyprctl dispatch "hl.dsp.exec_cmd(\"$cmd\", $rules)")" = ok ]; then exit 0; fi
  fi
fi

app="$HOME/.local/lib/carry/carry"
if [ "${1-}" = --summary ]; then exec "$app" "$@"; fi

# Return temporary graphics initialization allocations to glibc sooner.
export MALLOC_TRIM_THRESHOLD_="${MALLOC_TRIM_THRESHOLD_-65536}"
# GPUI probes both Vulkan and EGL. On NVIDIA Wayland, avoid loading a second
# driver stack unless the Vulkan window fails. Respect explicit driver choices.
if [ -n "${WAYLAND_DISPLAY-}" ] && [ -r /proc/driver/nvidia/version ] &&
   [ -f /usr/share/vulkan/icd.d/nvidia_icd.json ] &&
   [ -z "${__EGL_VENDOR_LIBRARY_FILENAMES+x}${__EGL_VENDOR_LIBRARY_DIRS+x}${VK_DRIVER_FILES+x}${VK_ICD_FILENAMES+x}" ]; then
  # On hybrid laptops GPUI can open a black Intel surface when only the
  # NVIDIA outputs are active. Leave mixed and internal displays alone.
  nvidia_only=false
  for output in /sys/class/drm/card*-*/enabled; do
    [ -r "$output" ] && read -r state < "$output" && [ "$state" = enabled ] || continue
    card=${output%%-*}
    if [ "$(readlink -f "$card/device/driver")" != /sys/bus/pci/drivers/nvidia ]; then
      nvidia_only=false
      break
    fi
    nvidia_only=true
  done
  if [ "$nvidia_only" = true ]; then
    export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/nvidia_icd.json
  else
    export __EGL_VENDOR_LIBRARY_FILENAMES='' CARRY_VULKAN_FIRST=1
  fi
fi
exec "$app" "$@"
