#!/system/bin/sh

SKIPMOUNT=false
PROPFILE=false
POSTFSDATA=true
LATESTARTSERVICE=true

DEVICE="$(getprop ro.product.device)"
if [ "$DEVICE" != "mars" ]; then
  abort "Mimiracastplus v1.0.0 supports only Xiaomi Mi 11 Pro (mars). Detected: $DEVICE"
fi

LEGACY_MODDIR="/data/adb/modules/miracast_pro_r2"
if [ -d "$LEGACY_MODDIR" ] && [ ! -e "$LEGACY_MODDIR/remove" ]; then
  abort "Remove the legacy Miracast Lite/Pro R2 Compatibility module and reboot before installing Mimiracastplus."
fi

PROP_NAME="persist.vendor.setWFDInfo.R2"
ORIGINAL_VALUE="$(resetprop -P "$PROP_NAME")"
if [ -n "$ORIGINAL_VALUE" ]; then
  printf '%s' "$ORIGINAL_VALUE" > "$MODPATH/original_property_value"
else
  touch "$MODPATH/original_property_missing"
fi

resetprop -n "$PROP_NAME" 3

WFD_CONFIG_SOURCE="/vendor/etc/wfdconfig.xml"
WFD_CONFIG_TARGET="$MODPATH/system/vendor/etc/wfdconfig.xml"
if [ ! -f "$WFD_CONFIG_SOURCE" ]; then
  abort "Missing $WFD_CONFIG_SOURCE"
fi

mkdir -p "${WFD_CONFIG_TARGET%/*}"
cp -af "$WFD_CONFIG_SOURCE" "$WFD_CONFIG_TARGET"

FPS_30_COUNT="$(grep -c '<VideoFps>30</VideoFps>' "$WFD_CONFIG_TARGET")"
FPS_60_COUNT="$(grep -c '<VideoFps>60</VideoFps>' "$WFD_CONFIG_TARGET")"
LEVEL_6_COUNT="$(grep -c '<Level>6</Level>' "$WFD_CONFIG_TARGET")"
LEVEL_7_COUNT="$(grep -c '<Level>7</Level>' "$WFD_CONFIG_TARGET")"

if [ "$FPS_30_COUNT" -eq 3 ] && [ "$FPS_60_COUNT" -eq 0 ]; then
  :
elif [ "$FPS_30_COUNT" -eq 0 ] && [ "$FPS_60_COUNT" -eq 3 ]; then
  :
else
  abort "Unexpected WFD FPS layout (30=$FPS_30_COUNT, 60=$FPS_60_COUNT)"
fi

if [ "$LEVEL_6_COUNT" -eq 2 ] && [ "$LEVEL_7_COUNT" -eq 0 ]; then
  :
elif [ "$LEVEL_6_COUNT" -eq 0 ] && [ "$LEVEL_7_COUNT" -eq 2 ]; then
  :
else
  abort "Unexpected WFD H.264 level layout (5.1=$LEVEL_6_COUNT, 5.2=$LEVEL_7_COUNT)"
fi

sed -i 's#<Level>6</Level>#<Level>7</Level>#g' "$WFD_CONFIG_TARGET"
sed -i 's#<VideoFps>30</VideoFps>#<VideoFps>60</VideoFps>#g' "$WFD_CONFIG_TARGET"

FPS_COUNT="$(grep -c '<VideoFps>60</VideoFps>' "$WFD_CONFIG_TARGET")"
LEVEL_COUNT="$(grep -c '<Level>7</Level>' "$WFD_CONFIG_TARGET")"
if [ "$FPS_COUNT" -ne 3 ] || [ "$LEVEL_COUNT" -ne 2 ]; then
  abort "Unexpected WFD XML layout (fps=$FPS_COUNT, h264_level=$LEVEL_COUNT)"
fi

set_perm "$MODPATH/post-fs-data.sh" 0 0 0755
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
set_perm_recursive "$MODPATH/system" 0 0 0755 0644

ui_print "- Device: $DEVICE"
ui_print "- Module: Mimiracastplus v1.0.0 by nwwsw"
ui_print "- Miracast R2 source and peer-sink handoff: enabled"
ui_print "- SELinux rule: system_server may read vendor_wfd_sys_prop"
ui_print "- WFD codec ceiling: 60 FPS (2K60 verified; 4K60 experimental)"
ui_print "- H.264 maximum level: 5.2"
ui_print "- Reboot required"
