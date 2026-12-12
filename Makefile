# Out-of-tree build. DKMS invokes this with KVER, KDIR and SRC set.
# SRC is src (applesmc_t2, before 7.3) or src-macsmc (Linux 7.3 and later).
KVER ?= $(shell uname -r)
KDIR ?= /lib/modules/$(KVER)/build
SRC  ?= src
MDIR := $(CURDIR)/$(SRC)

all modules:
	$(MAKE) -C $(KDIR) M=$(MDIR) modules

clean:
	$(MAKE) -C $(KDIR) M=$(MDIR) clean

.PHONY: all modules clean
