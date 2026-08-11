#!/system/bin/sh

PROP_NAME="persist.vendor.setWFDInfo.R2"
MODDIR="${0%/*}"

if [ -f "$MODDIR/original_property_value" ]; then
  ORIGINAL_VALUE="$(cat "$MODDIR/original_property_value")"
  resetprop -p "$PROP_NAME" "$ORIGINAL_VALUE"
elif [ -f "$MODDIR/original_property_missing" ]; then
  resetprop -p -d "$PROP_NAME"
  resetprop -d "$PROP_NAME"
fi
