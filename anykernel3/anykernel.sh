### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers

### AnyKernel setup
# global properties
properties() { '
kernel.string=SouthWest-NG clover kernel (dynamic) -mmckb BakaSU (Magisk-free)
do.devicecheck=0
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=clover
device.name2=clover_plus
device.name3=
device.name4=
device.name5=
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties

### AnyKernel install
# boot shell variables
BLOCK=/dev/block/bootdevice/by-name/boot;
IS_SLOT_DEVICE=0;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

# import functions/variables and setup patching - see for reference (DO NOT REMOVE)
. tools/ak3-core.sh;

# boot install
dump_boot; # unpack existing boot.img (kernel + ramdisk)

# ---- Remove any Magisk patch from the ramdisk for a clean BakaSU-only boot ----
ui_print " ";
ui_print "! Checking ramdisk for Magisk...";
if [ -f "$AKHOME/split_img/ramdisk.cpio" ]; then
  magiskboot cpio "$AKHOME/split_img/ramdisk.cpio" test >/dev/null 2>&1;
  magisk_state=$?;
  if [ "$magisk_state" -eq 1 ]; then
    ui_print "! Magisk found - restoring stock ramdisk";
    magiskboot cpio "$AKHOME/split_img/ramdisk.cpio" restore;
    # verify the ramdisk is now stock (0) before repacking
    magiskboot cpio "$AKHOME/split_img/ramdisk.cpio" test >/dev/null 2>&1;
    if [ "$?" -eq 0 ]; then
      ui_print "! Magisk removed - ramdisk restored to stock";
    else
      ui_print "! WARNING: Magisk restore incomplete";
    fi;
    # re-unpack the restored (clean) cpio into $RAMDISK so repack uses it
    rm -rf "$RAMDISK";
    unpack_ramdisk;
  elif [ "$magisk_state" -eq 2 ]; then
    ui_print "! ramdisk format unsupported by magiskboot - left as-is";
  else
    ui_print "! No Magisk found - ramdisk is clean";
  fi;
fi;

write_boot; # repack with new Image.gz-dtb (clean ramdisk), flash to boot
## end boot install
