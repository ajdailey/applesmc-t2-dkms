# The patched macsmc headers must win over the Apple Silicon
# include/linux/mfd/macsmc.h that 7.3 kernel headers ship.
LINUXINCLUDE := -I$(src)/include -I$(src)/include/uapi $(LINUXINCLUDE)

obj-m += macsmc-core.o macsmc-acpi.o macsmc-hwmon.o

ifneq ($(APPLESMC_T2_VERSION),)
ccflags-y += -DAPPLESMC_T2_VERSION='"$(APPLESMC_T2_VERSION)"' -include $(src)/module-version.h
endif
