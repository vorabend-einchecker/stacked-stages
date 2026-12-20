# stst - installation
#
#   make install DESTDIR=/path PREFIX=/usr
#
# SPDX-License-Identifier: GPL-2.0-only

PREFIX ?= /usr
DESTDIR ?=
LIBDIR ?= $(PREFIX)/lib/stst
SBINDIR ?= /sbin
INITDIR ?= /etc/init.d
HOOKDIR ?= /etc/stst/hooks

LIBFILES = $(wildcard lib/stst/*.sh)
PLUGINDIRS = store upper ptr fsck busy
HOOKDIRS = preMount postMount onMountFail onDegraded preUmount preDiscard \
	preCommit postCommit postUmount preCheckpoint
HOOKFILES = postMount/50-fstab preCheckpoint/50-openrc-deptree

install:
	install -d $(DESTDIR)$(LIBDIR) $(DESTDIR)$(SBINDIR) $(DESTDIR)$(INITDIR)
	install -m 0644 $(LIBFILES) $(DESTDIR)$(LIBDIR)/
	for d in $(PLUGINDIRS); do \
		install -d $(DESTDIR)$(LIBDIR)/$$d && \
		install -m 0644 lib/stst/$$d/*.sh $(DESTDIR)$(LIBDIR)/$$d/ ; \
	done
	sed 's|^\t\tSTST_LIBDIR=/usr/lib/stst$$|\t\tSTST_LIBDIR=$(LIBDIR)|' sbin/stst \
		>$(DESTDIR)$(SBINDIR)/stst
	chmod 0755 $(DESTDIR)$(SBINDIR)/stst
	ln -sf stst $(DESTDIR)$(SBINDIR)/mount.stst
	ln -sf stst $(DESTDIR)$(SBINDIR)/umount.stst
	ln -sf stst $(DESTDIR)$(SBINDIR)/stst-init
	install -d -m 0755 $(DESTDIR)/.stst-mnt
	sed 's|^STST_LIBDIR=$${STST_LIBDIR:-/usr/lib/stst}$$|STST_LIBDIR=$${STST_LIBDIR:-$(LIBDIR)}|' \
		openrc/stst.initd >$(DESTDIR)$(INITDIR)/stst
	chmod 0755 $(DESTDIR)$(INITDIR)/stst
	sed 's|^STST_LIBDIR=$${STST_LIBDIR:-/usr/lib/stst}$$|STST_LIBDIR=$${STST_LIBDIR:-$(LIBDIR)}|' \
		openrc/stst-shutdown.initd >$(DESTDIR)$(INITDIR)/stst-shutdown
	chmod 0755 $(DESTDIR)$(INITDIR)/stst-shutdown
	sed 's|^STST_LIBDIR=$${STST_LIBDIR:-/usr/lib/stst}$$|STST_LIBDIR=$${STST_LIBDIR:-$(LIBDIR)}|' \
		openrc/stst-checkpoint.initd >$(DESTDIR)$(INITDIR)/stst-checkpoint
	chmod 0755 $(DESTDIR)$(INITDIR)/stst-checkpoint
	sed 's|^STST_LIBDIR=$${STST_LIBDIR:-/usr/lib/stst}$$|STST_LIBDIR=$${STST_LIBDIR:-$(LIBDIR)}|' \
		openrc/stst-fsck.initd >$(DESTDIR)$(INITDIR)/stst-fsck
	chmod 0755 $(DESTDIR)$(INITDIR)/stst-fsck
	for d in $(HOOKDIRS); do \
		install -d $(DESTDIR)$(HOOKDIR)/$$d && \
		install -m 0644 hooks/$$d/README.rst $(DESTDIR)$(HOOKDIR)/$$d/ || exit 1 ; \
	done
	install -m 0644 hooks/README.rst $(DESTDIR)$(HOOKDIR)/
	for f in $(HOOKFILES); do \
		install -m 0755 hooks/$$f $(DESTDIR)$(HOOKDIR)/$$f || exit 1 ; \
	done

test:
	sh test/run.sh

.PHONY: install test
