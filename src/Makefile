# Built as applesmc_t2 so DKMS never archives the in-tree applesmc.ko.
obj-m += applesmc_t2.o
applesmc_t2-y := applesmc.o

ifneq ($(APPLESMC_T2_VERSION),)
ccflags-y += -DAPPLESMC_T2_VERSION='"$(APPLESMC_T2_VERSION)"' -include $(src)/module-version.h
endif
