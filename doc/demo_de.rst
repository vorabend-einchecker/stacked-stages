===============
stst – Die Demo
===============

Dieser Rundgang zeigt, was stst kann: Befehle zum Eintippen und das erwartete
Ergebnis. Er beginnt mit einem kleinen Stapel zum Wegwerfen und endet beim
Root-Dateisystem der Maschine, bis hin zum gezogenen Stecker.

Die Hintergründe stehen in `usage.rst <usage.rst>`_ (Stapel allgemein) und
`rootfs.rst <rootfs.rst>`_ (Root-Stapel), beide auf Englisch. English version:
`demo_en.rst <demo_en.rst>`_.

.. contents::
   :local:
   :depth: 2


Vorbereitung
============

Nötig sind ein Linux mit OpenRC, z. B. Alpine oder Gentoo, und eine Root-Shell.
Nimm für den zweiten Teil eine Maschine, die Du notfalls neu aufsetzen kannst
und an deren Konsole Du herankommst.

Werkzeuge installieren, hier unter Alpine::

   apk add git make squashfs-tools rsync

Dann stst::

   git clone https://github.com/vorabend-einchecker/stacked-stages
   cd stacked-stages
   make install


Ein Stapel zum Wegwerfen
========================

Alles spielt sich in ``/root/t`` ab. Bleib in derselben Shell: Die Befehle
benutzen die Variable ``T``.

Anlegen und mounten
-------------------

::

   T=/root/t
   mkdir -p $T/tree/sub $T/ext
   echo A >$T/tree/file
   echo hidden >$T/tree/sub/hidden
   echo foreign >$T/ext/foreign
   stst init -o name=t,store=squashfs $T/store $T/tree
   mount.stst $T/store $T/tree -o name=t,store=squashfs
   stst info t

``$T/tree`` besteht jetzt aus einer komprimierten, nur lesbaren Generation und
einer oberen Stufe im RAM (Upper), die alle Änderungen aufnimmt.

Übernehmen und verwerfen
------------------------

::

   echo new >$T/tree/new
   stst commit t
   echo oops >$T/tree/file
   stst discard t
   cat $T/tree/new $T/tree/file

Erwartet: ``new`` und ``A``. Der Commit hat die Generation ``00002`` gebaut; die
zweite Änderung ist weg.

Belegt
------

::

   exec 9<$T/tree/file
   echo x >$T/tree/x
   stst commit t; echo $?
   exec 9<&-
   stst commit t; echo $?

Erwartet: zuerst „is in use“ und 1, nichts ist committet, ``x`` ist noch da.
Nach dem Schließen der Datei 0 und eine neue Generation.

Ein anderes Dateisystem unter dem Stapel
----------------------------------------

Ein Bind-Mount verdeckt einen Teil des Stapels. Was kommt in die neue
Generation? Ohne weitere Angabe der Inhalt des Stapels::

   mount --bind $T/ext $T/tree/sub
   stst commit t --force
   ls $T/tree/sub

Erwartet: ``hidden``. stst hat den Bind-Mount ausgehängt und sagt das auch.

Mit ``--cross-fs`` das, was man sieht::

   mount --bind $T/ext $T/tree/sub
   stst commit t --cross-fs --force
   ls $T/tree/sub

Erwartet: ``foreign``, obwohl dort nichts mehr gemountet ist.

Hooks
-----

Eigene Programme laufen an festen Punkten. Dieses schreibt auf, was es
erfährt::

   for h in preMount postMount preUmount preDiscard preCommit postCommit postUmount; do
     f=/etc/stst/hooks/$h/99-demo
     printf '%s\n' '#!/bin/sh' 'env | grep ^STST_ | sort >>/tmp/stst-demo.log' 'echo >>/tmp/stst-demo.log' >$f
     chmod +x $f
   done
   echo y >$T/tree/y; stst commit t
   echo z >$T/tree/z; stst discard t
   cat /tmp/stst-demo.log

Erwartet: die Reihenfolge aus ``/etc/stst/hooks/README.rst``, dazu alte und neue
Generation, Ergebnis des Commits und mehr.

Aufräumen
---------

::

   umount.stst $T/tree
   rm /etc/stst/hooks/*/99-demo /tmp/stst-demo.log
   mount | grep /root/t

Erst wenn dort nichts mehr gemountet ist::

   rm -r /root/t


Der Root-Stapel
===============

Jetzt dasselbe für ``/``: Das Root-Dateisystem bleibt nur lesbar, alle Änderungen
gehen in den RAM. Ein geordneter Shutdown sichert sie, der nächste Boot schreibt
sie ins Root-Dateisystem.

Einrichten
----------

Noch läuft das System ohne Root-Stapel, die Änderungen sind also dauerhaft.
Dienste eintragen::

   rc-update add stst-shutdown shutdown
   rc-update add stst-checkpoint shutdown
   rc-update add stst-fsck boot
   rc-update -u

Eine Kopie der Kernel-Kommandozeile anlegen und sie dann ergänzen, alles in
derselben Zeile (Raspberry Pi: ``cmdline.txt`` auf der Boot-Partition)::

   init=/sbin/stst-init stst.root=store=plain stst.mode=stacked

Neu starten und nachsehen::

   stst info /
   dmesg | grep stst-init
   touch /.stst-mnt/lower/x

Erwartet: Der Stapel ist gemountet, und der letzte Befehl scheitert: Das echte
Root-Dateisystem ist nur lesbar.

Ist darin genug Luft? ::

   df -h /.stst-mnt/lower /.stst-mnt/rw

Jeder Commit braucht freien Platz in ``lower``, für den komprimierten Checkpoint
und die geänderten Dateien gleichzeitig. Ist dort doppelt so viel frei, wie
``rw`` insgesamt groß ist, reicht es auch bei vollem Upper sicher. Für den Test
`Voller Upper`_ weiter unten genügt etwas mehr als die Größe von ``rw``: Er
schreibt Nullen, und deren Checkpoint ist winzig.

.. important::

   Der Weg zurück: ``stst.mode=maint`` startet direkt auf dem Root-Dateisystem,
   für Kernel-Upgrades und andere Wartung. ``stst=off`` schaltet stst im Notfall
   ab. Beides gehört auf die Kernel-Kommandozeile. Liegt sie auf dem
   Root-Dateisystem selbst und nicht auf einer Boot-Partition, erreicht eine
   Änderung aus ``stacked`` den Bootloader erst einen Boot später.

Änderungen überstehen einen Neustart
------------------------------------

::

   echo hello >/etc/stst-demo
   reboot

Auf der Konsole ist zu sehen: Beim Shutdown werden die Änderungen als Checkpoint
gesichert, beim Boot ins Root-Dateisystem gefaltet. Danach::

   cat /etc/stst-demo /.stst-mnt/lower/etc/stst-demo

Erwartet: zweimal ``hello``.

Gleiche Größe, gleiche Zeit
---------------------------

Eine Änderung, die an Größe und Zeit nicht zu erkennen ist, etwa weil die Uhr
falsch ging::

   echo 1111 >/etc/stst-demo; touch -d '2020-01-01 00:00:00' /etc/stst-demo; reboot

Nach dem Boot::

   echo 2222 >/etc/stst-demo; touch -d '2020-01-01 00:00:00' /etc/stst-demo; reboot

Erwartet: ``cat /etc/stst-demo`` zeigt ``2222``.

Den Commit abschalten
---------------------

Eine Signaldatei verhindert jeden Commit, bis sie gelöscht wird. Sie braucht
selbst einen Commit, deshalb wird er hier angefordert::

   touch /.stst-nocommit-always; stst commit /; reboot

Nach dem Boot eine Änderung, die nicht überlebt::

   echo gone >/etc/stst-demo2; reboot

Erwartet: ``/etc/stst-demo2`` gibt es nicht. Zurück zum Normalzustand::

   rm /.stst-nocommit-always; reboot

Die Dateien ``/.stst-nocommit-once`` und ``/.stst-commit-once`` wirken nur für
einen Shutdown.

Voller Upper
------------

Nur mit Zugang zur Konsole. Was geschieht, wenn der RAM für die Änderungen voll
ist? Zuerst die Größen vergleichen: Das Root-Dateisystem (``lower``) braucht mehr
freien Platz, als der Upper (``rw``) insgesamt groß ist, denn der nächste Boot
schreibt die Datei dorthin::

   df -h /.stst-mnt/lower /.stst-mnt/rw

Dann, ohne ``bs=``: Mit großen Blöcken lässt ``dd`` manchmal etwas Platz frei::

   dd if=/dev/zero of=/fill
   df /

Erwartet: 0 freier Platz. Dann::

   reboot

Erwartet: Das System startet mit allen Diensten.
OpenRC konnte seinen Abhängigkeits-Cache nicht vollständig sichern; der Hook
``50-openrc-deptree`` hat das bemerkt und die beschädigte Datei gelöscht.
Andere Dateien, die beim Shutdown geschrieben wurden, können abgeschnitten
sein. Danach::

   rm /fill; reboot


Stecker ziehen
==============

Dafür ist stst gemacht. Ein Stromausfall kann allerdings den Datenträger selbst
beschädigen, vor allem eine billige SD-Karte; das kann kein Dateisystem
verhindern.

Im laufenden Betrieb
   ::

      echo lost >/etc/stst-demo3

   Eine Minute warten, dann den Strom trennen. Erwartet: Das System startet
   normal. ``/etc/stst-demo3`` ist weg, wie alle Änderungen seit dem letzten Boot.
Beim Shutdown
   Eine Datei ändern, ``reboot``, und den Strom trennen, während der Checkpoint
   geschrieben wird. Erwartet: entweder der alte oder der neue Stand, nichts
   dazwischen.
Beim Boot
   Dasselbe, während der Checkpoint ins Root-Dateisystem gefaltet wird. Erwartet:
   Der nächste Boot beginnt den Fold von vorn und schließt ihn ab.


Alles rückgängig machen
=======================

Die Dateien der Demo löschen und neu starten, damit auch das committet wird::

   rm -f /etc/stst-demo*
   reboot

Wer den Root-Stapel behalten will, ist fertig. Sonst mit ``stst.mode=maint``
starten, die Dienste austragen und die alte Kernel-Kommandozeile
wiederherstellen::

   rc-update del stst-shutdown shutdown
   rc-update del stst-checkpoint shutdown
   rc-update del stst-fsck boot
