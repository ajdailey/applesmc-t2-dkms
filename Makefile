# Out-of-tree build. DKMS invokes this with KVER and KDIR set.
KVER ?= $(shell uname -r)
KDIR ?= /lib/modules/$(KVER)/build
MDIR := $(CURDIR)/src

all modules:
	$(MAKE) -C $(KDIR) M=$(MDIR) modules

clean:
	$(MAKE) -C $(KDIR) M=$(MDIR) clean

.PHONY: all modules clean
