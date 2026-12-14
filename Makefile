# Out-of-tree build. DKMS invokes this with KVER, KDIR and SRC set.
# SRC is src (applesmc_t2, before 7.3) or src-macsmc (Linux 7.3 and later).
KVER ?= $(shell uname -r)
KDIR ?= /lib/modules/$(KVER)/build
SRC  ?= src
MDIR := $(CURDIR)/$(SRC)
# PACKAGE_VERSION from dkms.conf, recorded as each module's version.
APPLESMC_T2_VERSION ?= $(shell sed -n 's/^PACKAGE_VERSION="\(.*\)"$$/\1/p' $(CURDIR)/dkms.conf)

all modules:
	$(MAKE) -C $(KDIR) M=$(MDIR) APPLESMC_T2_VERSION=$(APPLESMC_T2_VERSION) modules

clean:
	$(MAKE) -C $(KDIR) M=$(MDIR) clean

.PHONY: all modules clean
