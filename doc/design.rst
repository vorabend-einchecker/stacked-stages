======================================
stst (Stacked Stages) – Designdokument
======================================

:Status: Entwurf
:Datum: 2026-12-12
:Projekt: stacked-stages
:Werkzeug: stst

.. contents:: Inhalt
   :depth: 2

.. sectnum::


Zweck und Geltungsbereich
=========================

stst (*Stacked Stages*) stellt Verzeichnisbäume – bis hin zur
Dateisystemwurzel – als geschichtete Dateisysteme bereit, die gegen
Stromausfälle gehärtet und trotzdem leicht zu warten sind. Das Grundprinzip:

* Die untere Schicht ist eine unveränderliche **Generation**, der letzte
  gewollte Zustand.
* Darüber liegt eine **Arbeitsschicht** (Upper), in der im Betrieb alle
  Änderungen landen.
* Ein **Commit** überführt die gemergte Sicht atomar in eine neue
  Generation. Ohne Commit fällt das System nach einem Neustart oder
  Stromausfall auf die letzte Generation zurück.

Ziele
-----

* Ein gemeinsames Werkzeug für alle bisherigen Einsatzfälle:
  SquashFS-Teilbäume (``squash_kernel``, ``squash_portage``,
  ``squash_home``), Overlay-RootFS (``init-overlay``) und
  RO/RW-geschützte Mountpoints (``mnt.system.rw``).
* Austauschbare Strategien für untere Schicht, Arbeitsschicht und
  Generationszeiger über ein einfaches Plugin-System aus Shell-Funktionen.
* Jeder Schritt ist atomar bzw. absturzsicher: Ein Stromausfall an
  beliebiger Stelle hinterlässt immer eine bootfähige, konsistente
  Generation.
* Ein Wartungsmodus, der transaktional arbeitet: Wartung schreibt nie in
  die gültige Generation.
* Dieselbe Implementierung für Embedded (Alpine, busybox, RPi) und Server
  (Gentoo, util-linux, xfs).
* Deklarative Konfiguration über ``fstab`` bzw. die Kernel-Kommandozeile.

Nicht-Ziele
-----------

* **Leistungs-Tiering** (heiße Blöcke auf schnellen Medien). Das gehört
  auf die Blockebene unterhalb des Dateisystems (dm-cache, lvmcache,
  dm-writecache) und ist zu stst orthogonal.
* Migration einzelner Dateien nach Zugriffshäufigkeit.
* Veränderung einer unteren Schicht, solange sie Teil eines gemounteten
  Overlays ist. Das ist bei OverlayFS undefiniert und wird konstruktiv
  ausgeschlossen.
* systemd-Integration in der ersten Ausbaustufe. OpenRC ist das
  Referenzsystem; die Architektur schließt systemd aber nicht aus.
* Alpine im ``diskless``-Modus. Dort ist die Wurzel bereits ein tmpfs,
  die Härtung leistet Alpine mit eigenen Mitteln (``lbu``, ``apkovl``);
  ein Root-Stapel ergibt dort keinen Sinn. Referenz für den Root-Stapel
  ist eine ``sys``-Installation.


Herkunft und Vorbilder
======================

Plan 9
------

Der File-Server von Plan 9 (später Fossil auf Venti) kombinierte zwei
Konzepte, die stst bewusst trennt:

Cache-Hierarchie
   RAM, Disk und WORM-Jukebox. Die Disk war ein blockweiser Cache vor dem
   WORM; die Wahrheit lag unten. Für stst ist das ein Block-Layer-Thema
   und außerhalb des Geltungsbereichs.

Dump
   Ein regelmäßiger, unveränderlicher Snapshot, read-only erreichbar unter
   ``/n/dump/YYYY/MMDD``. Das ist das Vorbild für Generationen, Commit und
   die Dump-Sicht in stst.

Bestehende Scripte
------------------

``squash_portage``
   Ursprüngliche Inspiration (Mathias Laurin, Weedy). SquashFS als Lower,
   Overlay mit Upper in tmpfs, Commit beim Stop über ``mksquashfs`` aus
   der gemergten Sicht.

``squash_kernel``, ``squash_home``
   Eigene Ableitungen für ``/usr/src`` bzw. generische Zielpfade. Zusätzlich
   ``revert`` (verwerfen ohne Commit).

``init-overlay``
   ``init=``-Wrapper für Gentoo: Root per Bind als Lower, tmpfs als Upper,
   ``pivot_root`` und ``exec chroot . /sbin/init``. Abschaltbar über
   ``overlay=disable`` bzw. ``/overlay/disable`` (Wartungsmodus).

``mnt.system.rw``
   OpenRC-Service, der ausgewählte, per ``fstab`` read-only gemountete
   Mountpoints zur Laufzeit rw bzw. wieder ro schaltet.

Verwandte Ansätze
-----------------

* Alpine *diskless mode* mit ``lbu commit``: ebenfalls ein Commit-Modell,
  aber auf Dateiliste/Archiv-Basis.
* Alpine-Initramfs-Option ``overlaytmpfs`` (zu verifizieren): Root ro plus
  tmpfs-Overlay, ohne Commit.
* RAUC, SWUpdate: A/B-Update-Systeme mit Bootloader-Zeiger.
* OpenWrt: SquashFS plus Overlay auf JFFS2/UBIFS bzw. F2FS.


Begriffe
========

Stapel
   Ein von stst verwalteter Verzeichnisbaum an einem Mountpoint, z. B.
   ``/``, ``/usr/src`` oder ``/var/lib/foo``. Ein Stapel hat genau einen
   Store, höchstens einen Upper und einen Modus. Seine Schichten von oben
   nach unten: Upper, null oder mehr Zwischenschichten, Generation.

Stufe
   Eine Schicht eines Stapels (engl. *stage*). Änderungen wandern durch
   Checkpoint und Fold von oben nach unten durch die Stufen.

Store
   Ablageort der Generationen eines Stapels: ein Verzeichnis, eine Partition
   oder ein Block-Device. Der Store-Typ bestimmt, wie Generationen gebaut,
   geklont und gemountet werden.

Generation
   Ein unveränderlicher Stand eines Stapels mit fortlaufender Nummer. Je nach
   Store eine Image-Datei, ein Verzeichnisbaum oder (beim ``plain``-Store)
   das Dateisystem selbst.

Zeiger
   Benannter, atomar umsetzbarer Verweis auf eine Generation: ``current``,
   ``previous``, ``valid``, ``pending``.

Upper
   Die Arbeitsschicht über der Generation: flüchtig (tmpfs, zram) oder
   persistent (Verzeichnis auf f2fs/ext4).

Gemergte Sicht
   Das, was am Mountpoint sichtbar ist: Generation plus Upper. Commits
   lesen grundsätzlich die gemergte Sicht. Dadurch muss stst die
   Whiteout- und Opaque-Semantik von OverlayFS nie selbst nachbilden.

Modus
   ``stacked``: Änderungen sind flüchtig, bis ein Commit erfolgt.
   ``maint``: Änderungen sind sofort dauerhaft (Wartung).

Commit
   Erzeugt aus der gemergten Sicht eine neue Generation und setzt
   ``current`` darauf.

Seal
   Abschluss einer Generation: ``sync``, Plausibilitätsprüfung,
   Umbenennung vom Arbeitsnamen auf den endgültigen Namen.

Discard
   Verwerfen des Uppers ohne Commit (bisher ``revert``).

Dump
   Read-only-Einhängen älterer Generationen zur Diagnose, für ``diff`` und
   Rollback.

Delta
   Unveränderlicher Abzug eines Uppers im Overlay-Format, als Teil einer
   Zwischenschicht.

Checkpoint
   Sichert den Upper als Delta in die Zwischenschicht darunter.

Fold
   Faltet Deltas in die Schicht darunter; in die Generation gefaltet ist
   das ein Commit. In einen Store ohne Generationen (``plain``) ist ein
   Fold eine Änderung der einzigen Generation an Ort und Stelle, von
   GenA nach GenB: schrittweise und nicht atomar, aber wiederholbar. Aus
   der Ferne betrachtet ist das dasselbe wie eine Wartung im Modus
   ``stst.mode=maint``, die nach und nach den nächsten Stand formt, ohne
   den alten zu erhalten.


Architektur
===========

Schichten
---------

::

   verwaltet durch mount                          OpenRC-Aufsatz
   ----------                                     --------------
   Definition   fstab | Kernel-Kommandozeile     rc.conf, /etc/conf.d/stst[.<name>]
                | mount -o                       oder noauto-Zeile der fstab
                       \                                  |
   Werkzeuge   mount.stst  umount.stst            Service stst.<name>,
               stst-init   stst (Kommando)        stst-shutdown
                       \                                  |
                        +------ Optionsstring + Laufzeitdatensatz ------+
                                           |
   Kern                  Parser, Stapel, Transaktionen (core.sh, stack.sh)
                                           |
   Plugins       store/*      upper/*      ptr/*       Hooks (Dateien, Funktionen)
               squashfs     none         symlink      preMount, postMount,
               erofs        tmpfs        file         preUmount, preCommit,
               writable     zram         ubootenv     postCommit, onMountFail,
               plain        persist                   onDegraded, preCheckpoint
                            delta

* Die **Verwaltung durch mount** ist die Basis. Ein Stapel ist dort durch Quelle,
  Ziel und einen **Optionsstring** vollständig beschrieben, wie jedes
  andere Dateisystem auch.
* Der **OpenRC-Aufsatz** setzt auf der Verwaltung durch mount auf. Er liest die
  Konfiguration so, wie OpenRC sie liefert, übersetzt sie in denselben
  Optionsstring und ruft denselben Kern auf. Es gibt nur ein
  Definitionsformat und nur einen Parser; Verhalten und Implementierung
  beider Verwaltungsarten bleiben dadurch konsistent.
* Der **Kern** kennt nur Fähigkeiten und Plugin-Funktionen, keine
  Dateisystemnamen.
* **Plugins** implementieren je einen Vertrag; **Hooks** erweitern den
  Ablauf an festen Punkten (siehe `Hooks`_).

Zwei Verwaltungsarten
---------------------

Ein Stapel wird von **genau einem** Verwalter betrieben. ``stst info``
zeigt ihn als ``managed-by`` an, die Herkunft der Definition als
``defined-by`` (``fstab``, ``mount options``, ``conf.d`` oder
``conf.d + fstab (noauto)``, später ``cmdline``). Der früher verwendete
Begriff „Welt“ ist bei Gentoo und Alpine durch die Paketverwaltung
belegt und entfällt.

Verwaltet durch mount (``managed-by mount``)
   Der Stapel steht in der ``fstab``, auf der Kernel-Kommandozeile
   (Root-Stapel) oder wird von Hand mit ``mount -t stst -o …``
   gemountet. Er wird von ``mount(8)`` bzw. ``localmount`` und
   ``stst-init`` gemountet. Widersprüche zwischen ``fstab`` und
   Kernel-Kommandozeile behandelt stst nicht anders als jedes andere
   Dateisystem: Das System muss dafür sauber konfiguriert sein.

Verwaltet durch OpenRC (``managed-by openrc``)
   Der Stapel wird als Service ``stst.<name>`` gestartet. Seine
   Definition kommt aus ``rc.conf`` und ``/etc/conf.d`` oder aus einer
   ``noauto``-Zeile der ``fstab``, die der Service gezielt verarbeitet.

Ein Stapel, der für beide Verwalter definiert ist, ist ein Fehler.

Berührungspunkte zwischen beiden Verwaltungsarten nach außen sind nur das
Kommando ``stst`` (für die erste Initialisierung und Operationen im
Betrieb) und der Laufzeitdatensatz.

Laufzeitdatensatz
-----------------

Beim Mount schreibt stst die wirksame Definition des Stapels nach
``/run/stst/<name>/stack``: ``managed-by``, ``defined-by``, die Quelle
wie geschrieben (``source``) und aufgelöst (``store``), Ziel,
vollständiger Optionsstring und, falls vorhanden, das rohe Optionsfeld
der ``fstab``-Zeile. Alle späteren Operationen auf dem gemounteten Stapel
(Commit, ``gc``, ``umount.stst``, Shutdown) verwenden genau diese
Definition, unabhängig davon, wer den Stapel verwaltet.

Der Datensatz ist nötig, weil die Konfiguration zur Laufzeit bereits
geändert sein kann: Ein Admin kann in ``fstab`` oder conf.d schon den
Aufbau für den nächsten Boot formuliert haben. Die gemountete Wahrheit
steht nur im Datensatz.

Fehlt der Datensatz, findet stst einen gemounteten Stapel trotzdem über
die Quelle des Overlays ``stst:<name>@<gen>`` im ``mountinfo`` und
rekonstruiert die Definition aus der Konfiguration, mit einer Warnung.

Fehlt beim Mount ein tmpfs unter ``/run`` (Boot ohne Initramfs,
``stst-init`` vor OpenRC), legt stst ihn selbst an: ``mode=0755``,
``nosuid``, ``nodev``, Größe 128 MByte, einstellbar mit
``stst.runsize=`` auf der Kernel-Kommandozeile. Danach nutzt das ganze
System diesen tmpfs; OpenRC übernimmt einen vorhandenen ``/run``-Mount
(zu verifizieren, siehe `Offene Punkte und zu verifizierende
Annahmen`_).

Das Laufzeitverzeichnis (Default ``/run/stst``) ist eine **globale**
Einstellung (``STST_RUN`` in der Umgebung, ``rc.conf`` oder
``/etc/conf.d/stst``), keine Option eines Stapels: Es muss bekannt
sein, bevor feststeht, um welchen Stapel es geht, sonst ließe sich der
Datensatz eines Stapels ohne ``fstab``-Zeile nicht finden.

Modi
----

``stacked``
   Standardbetrieb. Generation read-only, darüber ein Upper. Bei
   flüchtigem Upper überleben Änderungen nur per Commit.

``maint``
   Wartungsbetrieb. Änderungen sind sofort dauerhaft, schreiben aber nie in
   die gültige Generation:

   * Bei *image*-Stores: Generation plus **persistenter** Upper. Der
     Abschluss der Wartung ist ein Commit mit anschließendem Verwerfen des
     persistenten Uppers. Direktes Schreiben in ein entpacktes Image ist
     aus Platzgründen ausgeschlossen.
   * Bei *writable*-Stores: Klon der aktuellen Generation nach
     ``pending``, direkter rw-Mount ohne Overlay. Abschluss per Seal und
     Umsetzen von ``current``.
   * Beim ``plain``-Store: ``remount,rw`` (bisher ``mnt.system.rw`` bzw.
     ``overlay=disable``).

Der Modus lässt sich pro Stapel setzen; für den Root-Stapel über die
Kernel-Kommandozeile (``stst.mode=stacked|maint``, gleiche Begriffe in allen
Verwaltungsarten). Ein unbekannter Wert von ``stst.mode`` führt zu einer
Warnung und gilt als ``stacked``.

Der Standardbetrieb hieß zuvor ``sealed``. Das klang zu starr und war
doppelt belegt: „Seal“ bezeichnet weiterhin das Abschließen einer Generation
oder eines Deltas.


Mehrstufige Stapel
==================

Allgemein besteht ein Stapel aus Schichten (Stufen), von oben nach unten:

* genau eine **Arbeitsschicht** (Upper),
* beliebig viele **Zwischenschichten** aus Deltas, auch keine,
* genau eine **Generation** des Stores.

Der bisherige Fall ist ein Stapel der Tiefe zwei. Ein dreistufiger Stapel
bildet die Plan-9-Hierarchie aus RAM, Disk und WORM nach:

::

   tmpfs           flüchtig, schnell        nimmt alle Schreibzugriffe auf
     |  Checkpoint
   delta/...       persistent (f2fs/ext4)   Änderungen seit der Generation
     |  Fold
   gen/N.sqfs      unveränderlich           letzter gefalteter Stand

Übergänge
---------

Checkpoint
   Sichert den Inhalt der Arbeitsschicht als Delta in die Zwischenschicht.
   Die Kosten sind proportional zu den Änderungen seit dem Boot. Typische
   Auslöser: Shutdown, Intervall, Füllstand des Uppers. Nach einem
   Stromausfall gehen nur die Änderungen seit dem letzten Checkpoint
   verloren.

Fold
   Faltet Deltas und Generation zu einer neuen Generation. Das ist ein
   gewöhnlicher Commit aus der gemergten Sicht; danach sind die Deltas
   überholt. Teuer und selten: Wartung, Zeitplan, Delta-Volumen.

Für Embedded heißt das: Beim Shutdown läuft nur der billige Checkpoint,
der teure Neubau des Images erfolgt geplant.

Warum Deltas statt einer beschreibbaren Zwischenschicht
-------------------------------------------------------

Eine Zwischenschicht ist Lower des laufenden Overlays und darf nicht
verändert werden, solange es gemountet ist. Deltas umgehen das: Ein Delta
wird nur als *neues* ``lowerdir`` beim *nächsten* Mount aktiv. Das Delta
der laufenden Sitzung ist nicht Teil des laufenden Mounts.

Session-Delta
-------------

* Ein Checkpoint kopiert den Upper roh, also im Overlay-Format mit
  Whiteouts (Char-Device 0/0) und ``trusted.overlay.*``-xattrs:
  ``rsync -aHAX --numeric-ids`` bzw. ``cp -a`` nach
  ``delta/<basis>-<seq>.part``, dann ``sync``, ``rename``, ``sync``.
  Das Delta-Dateisystem muss ``trusted``-xattrs unterstützen.
* Der Upper wächst seit dem Boot nur. Jeder Checkpoint enthält daher alle
  vorherigen derselben Sitzung und ersetzt sie: Nach dem ``rename`` des
  neuen Deltas werden ältere Deltas derselben Sitzung entfernt. Die
  Sitzungskennung (``/proc/sys/kernel/random/boot_id``) liegt in
  ``delta/<basis>-<seq>.session`` *neben* dem Delta, nicht darin, weil
  sie sonst in der gemergten Sicht auftauchen würde.
* Beim Mount: ``lowerdir=delta/<neuestes>:…:delta/<ältestes>:gen/N``.
  Es zählen nur Deltas, deren Basis die Generation ``current`` ist; andere
  sind nach einem Fold überholt und werden von ``gc`` entfernt.
* Konsistenz wie beim Commit: eingefrorener Upper bzw. Checkpoint nach
  ``killprocs``; ohne das ist die Kopie unscharf.
* Ein Checkpoint schafft Dauerhaftigkeit, keinen Platz: Der RAM des Uppers
  wird erst beim nächsten Boot oder durch Rotation frei.
* Überschreitet die Anzahl der Deltas ``fold.max``, wird ein Fold fällig.
* ``redirect_dir=off,metacopy=off,index=off`` ist hier Pflicht, damit
  Deltas von der Struktur der Schichten darunter unabhängig bleiben.

Mehr als drei Stufen
--------------------

``stages=`` ist beliebig lang, z. B. tmpfs, Deltas auf schnellem Medium,
Deltas auf langsamerem Medium, Generation. Für einen Fold von einer
Delta-Schicht in eine tiefere Delta-Schicht muss stst die
Whiteout-Semantik nicht selbst nachbilden:

#. Privates Overlay mounten: ``lowerdir`` = Schichten unterhalb der
   Ziel-Schicht, ``upperdir`` = neues, leeres Delta auf dem Zielmedium
   (``.part``), ``workdir`` daneben.
#. ``rsync -aHAX --numeric-ids --delete -x`` aus der gemergten Sicht aller
   Schichten oberhalb in dieses Overlay. OverlayFS erzeugt dabei selbst
   die nötigen Whiteouts und Opaque-Markierungen.
#. Aushängen, ``workdir`` entfernen, ``sync``, ``rename``, ``sync``;
   gefaltete Deltas der oberen Schicht werden überholt.

Die Kosten sind ein ``stat`` über den ganzen Baum plus das Schreiben der
Änderungen.

Durchschreiben (experimentell)
------------------------------

Alternative mit verschachtelten Overlays: O1 = Generation plus
persistenter Upper, O2 = O1 als Lower plus tmpfs. Ein Checkpoint
synchronisiert die gemergte Sicht von O2 per rsync in O1. Formal ist das
eine Änderung am Lower von O2 und damit undefiniert. Inhaltlich nähert
sich O1 dabei nur der Sicht an, die O2 ohnehin zeigt; die gemergte Sicht
ändert sich nicht. Das macht die Variante plausibel, aber nicht
zugesichert. Nur als Option ``checkpoint.method=writethrough`` mit eigenen
Tests, nicht als Default.


Plugins
=======

Store-Plugins
-------------

+------------+------------+----------------------------+---------------------------------+---------------------------------------+
| Store      | Fähigkeit  | Generation                 | Modus ``stacked``               | Modus ``maint``                       |
+============+============+============================+=================================+=======================================+
| squashfs   | image      | ``gen/NNNNN.sqfs``         | Image (loop, ro) + Upper        | Image + persistenter Upper            |
+------------+------------+----------------------------+---------------------------------+---------------------------------------+
| erofs      | image      | ``gen/NNNNN.erofs``        | Image (loop, ro) + Upper        | Image + persistenter Upper            |
+------------+------------+----------------------------+---------------------------------+---------------------------------------+
| writable   | writable   | ``gen/NNNNN/`` (Baum)      | Baum (bind, ro) + Upper         | Klon nach ``pending``, direkt rw      |
|            | (+reflink) | auf f2fs, ext4, xfs        |                                 |                                       |
+------------+------------+----------------------------+---------------------------------+---------------------------------------+
| plain      | plain      | keine; das FS selbst       | ro, optional + flüchtiger Upper | ``remount,rw``                        |
+------------+------------+----------------------------+---------------------------------+---------------------------------------+

Generationen im ``writable``-Store werden geklont über:

``reflink``
   ``cp -a --reflink=always`` (xfs, btrfs). Eigene Inodes, geteilte Daten.
   Bevorzugt, wo verfügbar.

``hardlink``
   ``rsync --link-dest`` (f2fs, ext4, xfs). Unveränderte Dateien teilen
   den Inode. Beim Befüllen per rsync ist ``--inplace`` **verboten**.
   Im direkten ``maint``-Modus müssen schreibende Werkzeuge das
   Hardlink-Paar aufbrechen; ``>>`` tut das nicht. Daher ist ``hardlink``
   im ``maint``-Modus nur mit Vorsicht zulässig (siehe offene Punkte).
   Bekannte Einschränkung: Das Anlegen eines Hardlinks ändert ``nlink``
   und ``ctime`` von Dateien einer Generation, die gerade Lower ist.
   Inhalte und Namen bleiben unverändert; in der Praxis harmlos.

``copy``
   Vollständige Kopie. Rückfallebene.

Upper-Plugins
-------------

``none``
   Kein Overlay. Nur sinnvoll mit ``plain`` oder im ``maint``-Modus von
   ``writable``.

``tmpfs``
   Flüchtig im RAM. Größe und weitere Mount-Optionen über ``upper.opts``.

``zram``
   ext4 auf zram: flüchtig, komprimiert. Für knappes RAM.

``persist``
   Verzeichnis auf einem persistenten, beschreibbaren Dateisystem. Trägt
   eine Markierung der Basis-Generation (siehe `Datenlayout im Store`_).

Für jeden Upper gilt: ``workdir`` liegt im selben Dateisystem wie
``upperdir``. OverlayFS wird mit ``redirect_dir=off,metacopy=off,index=off``
gemountet, damit der Upper von der konkreten Lower-Struktur unabhängig
bleibt.

Zeiger-Plugins
--------------

``symlink`` (Default)
   Symlinks im Store, umgesetzt per ``ln -s`` auf temporären Namen und
   ``mv`` (``rename``). Zeigt der alte Zeiger auf ein Verzeichnis, ist
   ``mv -T`` nötig; busybox 1.31 (Alpine 3.12) kennt es nicht, für
   Image-Generationen (Dateien) genügt ``mv``.

``file``
   Textdatei mit der Generationsnummer, geschrieben als temporäre Datei
   plus ``rename``. Für Dateisysteme ohne Symlinks.

``ubootenv``
   Zeiger in der redundanten U-Boot-Umgebung. Für Image-Roots mit
   Bootloader-Fallback (spätere Ausbaustufe).

Plugin-Vertrag
--------------

Plugins sind Shell-Dateien unter ``lib/stst/<art>/<name>.sh``. Der Kern
ruft Operationen über einen Dispatcher auf, z. B.
``storeCall genBuild …``, der ``store_<name>_genBuild`` aufruft. Alle
Funktionen liefern 0 bei Erfolg, sonst einen Fehlercode, und schreiben
nichts auf stdout außer dokumentierten Rückgabewerten.

Store:

``caps``
   Gibt die Fähigkeiten aus: ``image``, ``writable``, ``plain``, optional
   ``reflink``, ``hardlink``.

``genList``
   Listet die vorhandenen, versiegelten Generationen.

``genMount <gen> <ziel> ro|rw``
   Mountet eine Generation.

``genBuild <sicht> <gen>``
   Baut aus der gemergten Sicht eine neue Generation unter Arbeitsnamen
   (``*.part``).

``genClone <gen> <neu>``
   Klont eine Generation (nur ``writable``).

``genSeal <gen>``
   ``sync``, Prüfung, Umbenennung auf den endgültigen Namen, ``sync``.

``genRemove <gen>``
   Entfernt eine Generation (nur durch ``gc``).

Upper:

``mount <basis> volatile|persistent``
   Stellt ``upper`` und ``work`` bereit.

``base <basis>``
   Liest bzw. setzt die Markierung der Basis-Generation.

``discard <basis>``
   Verwirft den Inhalt.

``freeze`` und ``rotate``
   Für den späteren unterbrechungsfreien Commit (siehe
   `Konsistenz beim Commit`_).

Zwischenschicht (Delta):

``deltaList <schicht> <basis>``
   Listet die gültigen Deltas zur Basis-Generation, neuestes zuerst.

``checkpoint <upper> <schicht> <basis>``
   Legt ein neues Session-Delta an und entfernt ältere derselben Sitzung.

``fold <von> <nach>``
   Faltet Deltas in eine tiefere Delta-Schicht (siehe
   `Mehr als drei Stufen`_).

Zeiger:

``get <store> <name>``
   Gibt die Generation aus, auf die der Zeiger verweist.

``set <store> <name> <gen>``
   Setzt den Zeiger atomar und mit ``sync``.

Belegung:

``users <mountpoint> [<lower>]``
   Sucht Benutzer aller Mounts an und unter diesen Pfaden, auch verdeckter.
   Eine Zeile pro Fund: ``<pid> <art>`` (bei ``proc``: ``file``, ``cwd``,
   ``root``, ``mapped``). Keine Ausgabe heißt: niemand gefunden. Ein
   Fehlercode heißt: Suche nicht möglich; der Kern warnt und macht weiter.


Datenlayout im Store
====================

::

   <store>/
       gen/
           00042.sqfs            versiegelte Generation (image)
           00043.sqfs
           00044.sqfs.part       Arbeitsname, wird bei gc entfernt
           00045/                versiegelte Generation (writable)
       current  -> gen/00043.sqfs
       previous -> gen/00042.sqfs
       valid    -> gen/00043.sqfs
       pending  -> gen/00045.part (nur writable, maint)
       upper/                    nur bei upper=persist
           upper/
           work/
           base                  Generationsnummer, auf die sich der Upper bezieht
       trial                     Zähler für Probestarts (Root, writable)
       delta/                    nur bei Stapeln mit Zwischenschicht
           00043-0007/           Delta 7 auf Basis-Generation 43
           00043-0007.session    Sitzungskennung dieses Deltas
           00043-0008.part/      Arbeitsname, wird bei gc entfernt

* Generationsnummern sind fünfstellig, dezimal und monoton (``max + 1``).
* Generationen mit ``.part`` gelten nie als gültig.
* ``gc`` behält ``current`` und die ``keep - 1`` nächstälteren
  versiegelten Generationen und entfernt nie Ziele von ``current``,
  ``valid`` oder ``pending``. Verwaiste Generationen, die neuer als
  ``current`` sind (abgebrochener Commit), sowie ``.part``-Reste werden
  immer entfernt. Ist ``current`` nicht auflösbar, entfernt ``gc`` nur
  ``.part``-Reste.
  ``previous`` schützt seine Generation nicht; wird sie entfernt, wird
  auch der Zeiger entfernt.
* Default ist ``keep=1``: In der Grundkonfiguration liegt kein alter
  Stand herum. Sobald die neue Generation validiert ist (siehe
  `Validierung`_), wird die vorige verworfen. Das Vorhalten älterer
  Generationen ist eine bewusste Konfiguration.


Transaktionen
=============

Commit
------

#. Hook ``preCommit``, bei Änderungen oder ``--force``.
#. Konsistenz herstellen: Der Stapel zieht an die Hilfsstelle um (siehe
   `Konsistenz beim Commit`_).
#. Ohne Änderungen und ohne ``--force`` weiter mit ``postCommit``.
#. Neue Generationsnummer ``N`` bestimmen.
#. ``genBuild`` nach ``gen/N.part`` aus der gemergten Sicht.
   Bei ``writable``: zuerst ``genClone current N.part``, dann ``rsync
   -aHAX --numeric-ids --delete -x`` aus der gemergten Sicht.
#. ``genSeal N``: ``sync``, Prüfung (``unsquashfs -s``, Test-Mount),
   ``rename`` auf ``gen/N``, ``sync``.
#. ``previous`` auf das bisherige ``current`` setzen.
#. ``current`` auf ``N`` setzen.
#. Hilfsstelle abräumen, Upper verwerfen (nach ``postCommit``). Bei ``persist`` genügt es, dass ``base`` nicht mehr zu
   ``current`` passt; das Leeren erfolgt sofort oder spätestens beim
   nächsten Start.
#. Validierung gemäß ``validate=``; beim Default ``build`` wird ``valid``
   sofort auf ``N`` gesetzt.
#. ``gc`` gemäß ``gc=`` (Default ``auto``: nach jedem Commit und jeder
   Validierung).
#. Hook ``postCommit``.

Absturzanalyse
--------------

+-----------------------------------+-------------------------------------+-----------------------------------------------------+
| Absturz während/nach Schritt      | Zustand im Store                    | Verhalten beim nächsten Start                       |
+===================================+=====================================+=====================================================+
| ``genBuild``                      | ``N.part`` unvollständig            | ``current`` unverändert; ``N.part`` wird von ``gc`` |
|                                   |                                     | entfernt; flüchtige Änderungen sind verloren        |
+-----------------------------------+-------------------------------------+-----------------------------------------------------+
| ``genSeal``, vor ``rename``       | ``N.part`` vollständig              | wie oben                                            |
+-----------------------------------+-------------------------------------+-----------------------------------------------------+
| nach ``rename``, vor Zeigern      | ``gen/N`` ohne Zeiger               | ``current`` alt; ``N`` verwaist, ``info`` meldet    |
|                                   |                                     | sie, ``gc`` entfernt sie gemäß ``keep``             |
+-----------------------------------+-------------------------------------+-----------------------------------------------------+
| zwischen ``previous`` und         | ``previous`` = ``current`` = alt    | alte Generation; harmlos                            |
| ``current``                       |                                     |                                                     |
+-----------------------------------+-------------------------------------+-----------------------------------------------------+
| nach ``current``, vor Verwerfen   | ``current`` = ``N``, persistenter   | ``base`` ≠ ``current`` → Upper wird verworfen;      |
| des Uppers                        | Upper mit ``base`` = alt            | sein Inhalt steckt bereits in ``N``                 |
+-----------------------------------+-------------------------------------+-----------------------------------------------------+
| vor Commit, persistenter Upper    | ``base`` = ``current``              | Upper wird weiterverwendet, nichts geht verloren    |
+-----------------------------------+-------------------------------------+-----------------------------------------------------+

Checkpoint
----------

#. Konsistenz herstellen.
#. Hook ``preCheckpoint``.
#. Upper roh nach ``delta/<basis>-<seq>.part`` kopieren, ``sync``.
#. Sitzungskennung nach ``delta/<basis>-<seq>.session`` schreiben.
#. ``rename`` auf ``delta/<basis>-<seq>``, ``sync``.
#. Ältere Deltas derselben Sitzung entfernen.

+-----------------------------------+-------------------------------------+-----------------------------------------------------+
| Absturz während/nach Schritt      | Zustand                             | Verhalten beim nächsten Start                       |
+===================================+=====================================+=====================================================+
| Kopieren                          | ``.part`` unvollständig             | ignoriert, ``gc`` entfernt es; es gilt der vorige   |
|                                   |                                     | Checkpoint                                          |
+-----------------------------------+-------------------------------------+-----------------------------------------------------+
| nach ``.session``, vor ``rename`` | ``.session`` ohne Delta             | ignoriert, ``gc`` entfernt es                       |
+-----------------------------------+-------------------------------------+-----------------------------------------------------+
| nach ``rename``, vor Entfernen    | zwei Deltas derselben Sitzung       | beide werden gestapelt, das neuere oben; redundant, |
|                                   |                                     | aber korrekt                                        |
+-----------------------------------+-------------------------------------+-----------------------------------------------------+

Fold
----

Ein Fold in die Generation ist ein Commit, dessen gemergte Sicht die
Deltas einschließt. Nach dem Umsetzen von ``current`` passen die Deltas
nicht mehr zur Basis und werden ignoriert; ``gc`` entfernt sie. Ein
Absturz vor dem Umsetzen lässt Generation und Deltas unverändert gültig.

Wartung bei ``writable``-Stores
-------------------------------

#. ``genClone current N.part``; ``pending`` auf ``N.part`` setzen.
#. ``N.part`` direkt rw am Mountpoint mounten.
#. Wartungsarbeiten.
#. ``stst seal``: ``genSeal N``, ``previous`` und ``current`` umsetzen,
   ``pending`` entfernen.

Ein Absturz während der Wartung lässt ``current`` unberührt. Beim nächsten
Start im Modus ``stacked`` läuft die alte Generation; ``pending`` bleibt
zum Fortsetzen (``maint``) oder Verwerfen (``discard``) erhalten.

Boot-Validierung und Fallback
-----------------------------

* Schlägt ``genMount current`` fehl, gibt es **keinen automatischen
  Rückfall**. stst meldet, welche Stufe gescheitert ist und welche
  Generationen und Zeiger vorhanden sind; der Administrator entscheidet.
  Konfigurierbare Reaktionen (``onmountfail=``) sind möglich, aber nicht
  Default.
* ``stst validate`` setzt ``valid`` auf ``current``. Es läuft spät im
  Boot (eigener OpenRC-Service im Default-Runlevel) oder manuell.
* Root mit ``writable``-Store: ``stst-init`` zählt ``trial`` hoch,
  solange ``current`` ≠ ``valid``. Überschreitet der Zähler die Grenze,
  bootet ``valid``. ``validate`` setzt den Zähler zurück.
* Root mit ``image``-Store: Fallback braucht den Bootloader
  (``ubootenv``) oder das Initramfs; spätere Ausbaustufe.


Validierung
-----------

Validierung setzt ``valid`` auf eine Generation und gibt damit ältere
Generationen für ``gc`` frei. Worin sie besteht, bestimmt der
Einsatzfall über ``validate=``:

``build`` (Default)
   Erfolgreicher Bau, ``sync`` und Prüfung beim Seal genügen.
``mount``
   Erst ein erfolgreicher Mount validiert (zu klären).
``manual``
   Nur ``stst validate``.

Offen ist, ob Validierung als Plugin ausgeführt werden kann, im
Hintergrund laufen darf und welche Prüfung über ``unsquashfs -s`` hinaus
sinnvoll ist (ein ``fsck`` für SquashFS gibt es nicht; eine vollständige
Prüfung bedeutet, alle Daten zu lesen).


Konsistenz beim Commit
======================

Ein Commit muss eine Sicht lesen, in die nicht gleichzeitig geschrieben
wird. Stufen:

Umziehen und verweigern
   Ist der Stapel belegt, wird der Commit verweigert. Ob er belegt ist,
   entscheidet der Kernel mit ``umount``. Weil der Inhalt danach noch
   gebraucht wird, bekommt der Stapel vorher einen zweiten Mountpunkt, die
   Hilfsstelle (``/run/stst/<name>/view``)::

      mount --bind <target> <view>    (commit.fs=cross: --rbind)
      umount <target>                 belegt: Abbruch, nichts ist committet
      mksquashfs <view> …
      umount <view>                   erst das beendet das Overlay

   Der Kernel zählt Benutzer pro Mount, nicht pro Dateisystem: Die
   Hilfsstelle macht ``<target>`` nicht belegt und hält das Overlay am Leben.
   Prüfen und Aushängen sind ein Schritt, dazwischen kann niemand eine Datei
   öffnen. Während des Baus kennt nur stst die Hilfsstelle; ``<target>``
   zeigt solange die alte Generation, nur lesbar.

   * Scheitert der Commit, hängt stst den Stapel auf demselben Weg zurück,
     mit allen Änderungen. Dasselbe geschieht beim nächsten Aufruf, wenn ein
     Commit abgebrochen wurde und die Hilfsstelle noch da ist. Läuft er noch
     (``view.pid``), wird der Aufruf verweigert.
   * ``--make-rprivate`` ist nötig: Wo Mounts geteilt sind (systemd), würde
     das Aushängen an ``<target>`` sonst die Hilfsstelle erreichen.
   * ``postCommit`` sieht den Inhalt an der Hilfsstelle (``STST_VIEW``),
     nur lesbar: Die Generation ist gebaut, Änderungen gingen verloren.
   * Hält ein Prozess eines Hooks die Hilfsstelle fest, löst stst sie mit
     ``umount -l``. Der Commit ist dann schon fertig.

   Verworfen: ``fuser -m``. Es vergleicht Gerätenummern. Auf OverlayFS haben
   Dateien eine andere als der Mountpunkt, ``fuser`` (psmisc 23.7, busybox)
   sieht deshalb nur Arbeitsverzeichnisse und laufende Programme; mit
   ``xino=on`` findet psmisc auch die Dateien. Bei einem Bind-Mount meldet es
   dagegen alle Benutzer des Dateisystems dahinter.

Vorher nachsehen (``busy=``)
   ``umount`` sagt nur, *dass* ein Mount belegt ist, und erst beim Aushängen.
   Dann ist ``preCommit`` schon gelaufen, und Untermounts sind ausgehängt.
   Deshalb sucht vorher ein Plugin nach Benutzern des Stapels, seiner
   Untermounts und seiner Generation. Findet es welche, nennt stst sie und
   bricht ab. Das gilt für jedes Aushängen, auch ohne Commit.

   Die Vorprüfung ersetzt das Verfahren mit der Hilfsstelle nicht: Jede Suche
   hat eine Lücke bis zum Aushängen, ``umount`` behält das letzte Wort.
   Übersieht sie jemanden oder ist sie nicht möglich, entscheidet es allein,
   ebenso bei ``busy=none``.

   ``proc`` (Default) sucht in ``/proc`` über die Mount-ID: ``fdinfo`` nennt
   sie (``mnt_id``), sie steht im ersten Feld von ``mountinfo``. Für ``cwd``,
   ``root`` und eingeblendete Dateien (auch laufende Programme) genügt der Pfad
   nicht, er passt auch bei verdeckten Mounts und in anderen
   Mount-Namespaces; das Plugin öffnet sie deshalb über ihren Link in
   ``/proc``. Nicht gefunden werden gebundene Unix-Sockets, Loop-Devices und
   Threads mit eigener Tabelle offener Dateien. Laufzeit des Prototyps unter
   busybox ash (Kernel 6.18, zwei Kerne): 0,02 s bei 74 Prozessen, 0,19 s bei
   1075, 0,85 s bei 3075 mit 159 000 offenen Dateien.

   Ein Plugin ``fuser`` gibt es nicht, aus den oben genannten Gründen.
   Verworfen wurde auch, ``preCommit`` erst an der Hilfsstelle laufen zu
   lassen: Werkzeuge mit festem Pfad (``emerge --sync``) erreichten den Stapel
   dann nicht mehr.

Shutdown vor ``localmount``
   ``localmount`` hängt beim Herunterfahren alle Dateisysteme aus und
   beendet dabei per ``fuser -k`` alle Prozesse, die sie benutzen (laut
   OpenRC-Quelltext, ``do_unmount``). Ein Commit muss also vorher laufen.
   ``stst-shutdown`` und ``stst-checkpoint`` halten ``localmount`` deshalb
   aktiv und laufen nach ``killprocs`` (siehe `Dienste im
   Shutdown-Runlevel`_). ``localmount`` benutzt ``fuser -m`` und übersieht
   auf OverlayFS offene Dateien ebenso (siehe oben).

Eingefrorener Upper (spätere Ausbaustufe)
   ``mount -o remount,ro`` des Overlays, danach Commit aus der nun
   konsistenten Sicht. Scheitert mit ``EBUSY``, solange Dateien zum
   Schreiben offen sind; Hooks können Dienste zum Neu-Öffnen bewegen.

Rotation ohne Unterbrechung (spätere Ausbaustufe)
   Upper einfrieren, neues Overlay mit ``lowerdir=U1:gen`` und frischem
   ``U2`` über den alten Mount stapeln, alten Mount mit ``umount -l``
   lösen, Commit im Hintergrund in einem privaten Mount-Namespace. Nicht
   für ``/`` anwendbar.

Auslöser für Commits:

* ``manual``: ``stst commit <stapel>``
* ``shutdown``: beim Herunterfahren, unterdrückbar über Signaldatei
* ``idle``: nach Ruhephase (z. B. AutoFS-Expire), spätere Ausbaustufe
* Füllstand des flüchtigen Uppers, spätere Ausbaustufe


Konfiguration
=============

fstab
-----

::

   # <store>          <mountpoint>     <type>  <options>                                       <dump> <pass>
   %stst/kernel-src   /usr/src         stst  name=kernel-src,store=squashfs,upper=tmpfs,commit=shutdown           0 0
   /store/var-lib     /var/lib         stst  name=var-lib,store=writable,upper=tmpfs,commit=manual,keep=3       0 0
   /dev/mmcblk0p3     /opt/data        stst  name=data,store=plain,upper=none,mode=stacked                      0 0
   /store/etc-app     /etc/app         stst  name=app,stages=tmpfs:delta:squashfs,checkpoint=shutdown,fold.max=8   0 0

+----------------+--------------------------------------------+----------------+----------------------------------------------+
| Option         | Werte                                      | Default        | Bedeutung                                    |
+================+============================================+================+==============================================+
| ``name``       | Bezeichner                                 | aus Mountpoint | Name des Stapels; Quelle im ``mountinfo``,   |
|                |                                            |                | Name der Konfigurationsdatei                 |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``store``      | ``squashfs``, ``erofs``, ``writable``,     | –              | Store-Plugin                                 |
|                | ``plain``                                  |                |                                              |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``upper``      | ``none``, ``tmpfs``, ``zram``,             | ``tmpfs``      | Upper-Plugin                                 |
|                | ``persist[:pfad]``                         |                |                                              |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``upper.opts`` | Liste (siehe `Listenwerte`_)               | ``mode=0755``  | Optionen für das Upper-Plugin, bei ``tmpfs`` |
|                |                                            |                | dessen Mount-Optionen; pro Schlüssel mit dem |
|                |                                            |                | Default zusammengeführt                      |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``mode``       | ``stacked``, ``maint``                     | ``stacked``    | Betriebsmodus                                |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``commit``     | ``none``, ``manual``, ``shutdown``,        | ``shutdown``   | Auslöser für Commits                         |
|                | ``idle``                                   |                |                                              |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``commit.fs``  | ``one``, ``cross``                         | ``one``        | andere Dateisysteme unter dem Stapel beim    |
|                |                                            |                | Commit                                       |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``keep``       | Anzahl                                     | ``1``          | Aufzubewahrende Generationen für ``gc``      |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``gc``         | ``auto``, ``manual``                       | ``auto``       | ``gc`` nach jedem Commit und jeder           |
|                |                                            |                | Validierung oder nur manuell                 |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``validate``   | ``build``, ``mount``, ``manual``           | ``build``      | Siehe `Validierung`_                         |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``lower``      | Pfad                                       | Mountpoint     | Wohin die Generation gemountet wird; siehe   |
|                |                                            |                | `Mountpunkte und Notbetrieb`_                |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``upper.path`` | Pfad                                       | ``/run/stst/`` | Ort des Uppers; bei ``tmpfs`` legt stst dort |
|                |                                            | ``<name>/rw``  | einen eigenen tmpfs an                       |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``onerror``    | ``ro``, ``fail``                           | ``ro``         | Scheitern von Upper oder Overlay: Warnung    |
|                |                                            |                | (Generation read-only nutzbar) oder Fehler   |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``squashfs.``  | ``xz``, ``zstd``, ``gzip``, …              | siehe unten    | Kompressor für ``mksquashfs``                |
| ``comp``       |                                            |                |                                              |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``squashfs.``  | Liste                                      | –              | weitere Argumente für ``mksquashfs``         |
| ``opts``       |                                            |                |                                              |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``busy``       | ``proc``, ``none``                         | ``proc``       | Suche nach Benutzern vor dem Aushängen       |
|                |                                            |                | (siehe `Konsistenz beim Commit`_)            |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``hookdir``    | Pfad                                       | ``/etc/stst/`` | Verzeichnis der Datei-Hooks (siehe `Hooks`_) |
|                |                                            | ``hooks``      |                                              |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``signal.``    | Benutzername oder ``any``                  | ``root``       | Eigentümer, dessen Signaldateien zählen      |
| ``owner``      |                                            |                | (siehe `Signaldateien`_)                     |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``progress``   | ``auto``, ``on``, ``off``                  | ``auto``       | Fortschrittsbalken beim Bau einer            |
|                |                                            |                | Generation; ``auto``: wenn stdout ein        |
|                |                                            |                | Terminal ist                                 |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``clone``      | ``auto``, ``reflink``, ``hardlink``,       | ``auto``       | Klonverfahren für ``writable``               |
|                | ``copy``                                   |                |                                              |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``ptr``        | ``symlink``, ``file``, ``ubootenv``        | ``symlink``    | Zeiger-Plugin                                |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``ovl.opts``   | Liste                                      | siehe          | Durchreichen an OverlayFS; pro Schlüssel mit |
|                |                                            | `Defaults`_    | dem Default zusammengeführt                  |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``stages``     | Schichten von oben nach unten, getrennt    | aus ``upper``  | Mehrstufiger Stapel, z. B.                   |
|                | durch ``:``                                | und ``store``  | ``tmpfs:delta:squashfs``; ersetzt ``upper``  |
|                |                                            |                | und ``store``                                |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``checkpoint`` | ``none``, ``manual``, ``shutdown``,        | ``shutdown``   | Auslöser für Checkpoints                     |
|                | ``interval``, ``fill``                     |                | (nur mit Zwischenschicht)                    |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``fold.max``   | Anzahl                                     | ``8``          | Fold wird fällig ab dieser Anzahl Deltas     |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| delta.format   | ``squashfs``, später ``dir``               | ``squashfs``   | Format der Deltas; zuerst nur ``squashfs``   |
|                |                                            |                | (Root-Stapel)                                |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| fold.checksum  | ``auto``, ``on``, ``off``                  | ``auto``       | Inhaltsvergleich beim Fold: Dateien in den   |
|                |                                            |                | Deltas (nach ``--force`` das ganze Root),    |
|                |                                            |                | das ganze Root, keiner                       |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``fsck``       | ``auto``, ``force``, ``off``               | ``auto``       | Prüfung des Träger-Dateisystems vor dem Bau  |
|                |                                            |                | des Root-Stapels                             |
+----------------+--------------------------------------------+----------------+----------------------------------------------+

Default von ``commit`` (Architektenentscheidung): ``shutdown`` für alle
Stapel. Welche Einsatzfälle überwiegen werden, ist nicht abzuschätzen;
maßgeblich ist das Verhalten der Vorgänger-Scripte. Dort war der Commit beim
Abbau der Normalfall und das Verwerfen die Wahl des Admins.

Kompressor-Defaults: Bei zwei Schichten immer ``xz``. Bei drei oder mehr
Schichten ``zstd`` für Zwischenschichten und ``xz`` für die unterste.

Quelle
------

Die Quelle ist ein absoluter Pfad oder ``%stst/<verzeichnis>``. Der
Platzhalter ``%stst/`` steht für das Store-Verzeichnis ``STST_STOREDIR``
(Default ``/var/lib/stst``); ``%stst/kernel-src`` ist also
``/var/lib/stst/kernel-src``. Andere relative Quellen sind ein Fehler.

* ``/var/lib`` statt ``/var/cache``: Nach FHS darf ``/var/cache``
  gelöscht werden, ohne dass Daten verloren gehen. Die Generationen sind
  aber die einzige Kopie, nach ``init --clear`` ist der Baum darunter
  leer. Zustandsdaten einer Anwendung gehören nach ``/var/lib/<paket>``.
* ``STST_STOREDIR`` ist wie ``STST_RUN`` eine globale Einstellung
  (Umgebung, ``rc.conf``, ``/etc/conf.d/stst``). Wer für einen Stapel
  einen anderen Ort will, schreibt einen absoluten Pfad.
* Fehlt ``STST_SOURCE`` in conf.d, gilt ``%stst/<name>``.
* ``%stst/`` ist der einzige Platzhalter. ``stst:///pfad`` und ähnliche
  Schreibweisen wurden verworfen: Absolute Pfade versteht jeder, und der
  Doppelpunkt ist durch NFS belegt.
* Das Präfixzeichen schützt vor einer Eigenheit von util-linux ``mount``:
  Es macht aus einer relativen Quelle einen absoluten Pfad, wenn es im
  aktuellen Verzeichnis einen gleichnamigen Pfad gibt (geprüft mit
  util-linux 2.39; busybox reicht die Quelle unverändert durch). Ein
  Verzeichnis ``%stst`` legt praktisch niemand an.
* Der Laufzeitdatensatz enthält beide Formen. Spätere Operationen
  verwenden den beim Mount aufgelösten Pfad; eine Änderung von
  ``STST_STOREDIR`` wirkt erst beim nächsten Mount.
* Für den Root-Stapel und für Stapel, die ``/var/lib`` enthalten, gilt
  der Default nicht, weil der Store nicht im Stapel liegen darf.

Defaults
--------

Alle Defaults stehen an einer Stelle, ``lib/stst/defaults.sh``: die
globalen Einstellungen (``STST_RUN``, ``STST_STOREDIR``,
``STST_RUNSIZE``) und je Option ihr Default und ihre Einordnung:

``always``
   Alles, was das laufende System oder die persistenten Daten
   beeinflusst. ``export-as`` schreibt diese Optionen immer mit ihrem
   wirksamen Wert, auch ungesetzt, und den Store als absoluten Pfad.
``ifset``
   Nur ``progress`` (reine Anzeige) sowie ``lower`` und ``upper.path``,
   die aus Ziel bzw. Name abgeleitet werden. ``export-as`` schreibt sie
   nur, wenn sie gesetzt sind. Dass die Generation per Default am
   Mountpoint liegt (Notbetrieb), ist ein Grundprinzip und wird nicht
   geändert; ein exportiertes ``lower`` müsste sonst bei jeder Änderung
   des Ziels von Hand nachgezogen werden.

Listenwerte mit Schlüsseln (``upper.opts``, ``ovl.opts``) werden wie bei
``mount`` pro Schlüssel mit ihrem Default zusammengeführt; der Wert des
Admins gewinnt. Defaults: ``upper.opts=mode=0755``,
``ovl.opts=redirect_dir=off|metacopy=off|index=off``. Exportiert wird die
wirksame Summe. ``squashfs.opts`` ist eine Argumentliste ohne Schlüssel:
ein gesetzter Wert, auch ein leerer, ersetzt den Default.

Damit gilt für Updates: Wer seine Stapel mit ``export-as`` exportiert und
die Ausgabe als Konfiguration verwendet, kann eine neue Version
installieren, ohne dass sich das Verhalten ändert. Neue Defaults lassen
sich danach getrennt prüfen und übernehmen. Grenze: Eingefroren werden
die Defaults von stst, nicht die der Werkzeuge und des Kernels
(Blockgröße und Kompression von ``mksquashfs``, Größe eines tmpfs,
Overlay-Features der Kernel-Konfiguration). Was davon für Kompatibilität
wichtig ist, wird als Default von stst ausdrücklich gesetzt, wie die
Overlay-Optionen.

Ein gemounteter Stapel behält über seinen Laufzeitdatensatz die
Definition, mit der er gemountet wurde.

Listenwerte
-----------

Werte, die aus mehreren Elementen bestehen (``upper.opts``,
``squashfs.opts``, ``ovl.opts``), trennen die Elemente mit ``|``. Komma
und Leerzeichen sind durch die ``fstab`` belegt, ``:`` durch OverlayFS
(``lowerdir=a:b``) und ``stages=``, ``=`` durch die Schlüssel.

* Jedes Plugin setzt die Liste passend für sein Werkzeug um:
  ``squashfs.opts=-b|1M|-no-xattrs`` wird zu den einzelnen Argumenten
  ``-b 1M -no-xattrs`` für ``mksquashfs``; ``upper.opts=size=2g|mode=0755``
  wird zu ``-o size=2g,mode=0755`` für ``mount``.
* Ohne eigene Umsetzung gilt: ``|`` wird zu einem Leerzeichen, die Liste
  also zu einzelnen Wörtern.
* Elemente können daher keine Leerzeichen enthalten. Für util-linux
  ``mount`` wäre ``\040`` in der ``fstab`` möglich; stst stützt sich
  darauf nicht, weil das Verhalten von busybox ungeprüft ist.
* Auf der Shell muss ``|`` gequotet werden: ``mount -o 'upper.opts=…'``.
* Anführungszeichen mit Kommas werden nicht unterstützt; es gibt nur
  diesen einen Weg.

conf.d (verwaltet durch OpenRC)
-------------------------------

Die Konfiguration eines Service-Stapels folgt OpenRC: ``openrc-run``
liest ``/etc/rc.conf``, ``/etc/conf.d/stst`` und
``/etc/conf.d/stst.<name>`` in dieser Reihenfolge ein, und stst
übernimmt das Ergebnis aus der Umgebung. Woher ein Wert stammt, ist wie
überall unter OpenRC nicht feststellbar; spätere Dateien überschreiben
frühere.

* Ein Schlüssel ``foo.bar`` der Optionssyntax heißt ``STST_FOO_BAR``;
  Quelle und Mountpoint heißen ``STST_SOURCE`` und ``STST_TARGET``.
  Listenwerte verwenden auch hier ``|``.
* ``STST_<KEY>_<name>`` (OpenRC-Stil wie ``config_eth0``) gewinnt über
  ``STST_<KEY>``. Im Variablennamen steht ``_`` für jedes Zeichen von
  ``<name>`` außer Buchstaben und Ziffern: ``STST_UPPER_kernel_src``.
* Unbekannte ``STST_*``-Variablen werden als vermutlicher Tippfehler
  gemeldet.
* Der Service übersetzt die Werte in den Optionsstring und ruft damit den
  Kern auf, genau wie ``mount.stst``.
* Alternativ verarbeitet der Service eine ``noauto``-Zeile der ``fstab``
  gleichen Namens (``name=``). Das ist ein typischer Einsatzfall, in dem
  conf.d die Zeile ergänzen darf oder sogar muss: Schlüssel der
  ``fstab``-Zeile gelten, conf.d füllt die übrigen. Dieser Fall wird
  ausdrücklich erkundet. Zeigen sich funktionale oder architektonische
  Schwierigkeiten, wird auf „ein Stapel, ein Verwalter“ reduziert und das
  Zusammenführen später oder gar nicht umgesetzt.
* Außerhalb von ``openrc-run`` (Tests, Aufruf des Init-Scripts ohne
  ``rc-service``) liest stst die drei Dateien selbst in derselben
  Reihenfolge ein; das bildet OpenRC nach, ohne davon abzuweichen.
* Stapelnamen beginnen mit einem Kleinbuchstaben und bestehen aus
  ``a-z``, ``0-9``, ``.``, ``_``, ``-``. Damit ist ``STST_UPPER_OPTS``
  (Schlüssel) nie mit ``STST_UPPER_<name>`` zu verwechseln.
* Ohne ``name=`` leitet sich der Name aus dem Mountpoint ab: ``/usr/src``
  wird ``usr-src``, ``/`` wird ``root``.
* Allgemeine Vorgaben aus conf.d gelten **nicht** für Stapel der
  Verwaltung durch mount; für diese gelten nur die eingebauten Defaults.
  ``info`` zeigt ``managed-by`` und ``defined-by`` an.

Kernel-Kommandozeile (Root-Stapel)
----------------------------------

::

   root=/dev/mmcblk0p2 ro init=/sbin/stst-init stst.root=store=plain,upper=tmpfs
   root=/dev/mmcblk0p2 ro init=/.stst/init stst.root=stages=tmpfs:delta:squashfs stst.init=/sbin/init

* ``stst.root=`` verwendet dieselbe Optionssyntax wie die ``fstab``.
* ``stst.mode=maint`` ist die Kurzform für den Wartungsstart.
* ``stst.init=`` (Alias ``originit=``) bestimmt das ursprüngliche Init.
* ``stst=off`` schaltet stst ab; ``overlay=disable`` ist ein Alias
  (Kompatibilität mit ``init-overlay``).
* ``stst.onerror=ro|init|shell|panic`` bestimmt die Fehlerpolitik.
* Bei Root aus einer ``writable``- oder ``plain``-Generation kann
  ``/etc/conf.d/stst.root`` aus der Generation selbst gelesen werden,
  bevor das Overlay entsteht. Die Konfiguration ist damit versioniert.

Hooks
-----

Hooks erweitern den Ablauf an festen Punkten. Es sind ausführbare Dateien in
``<hookdir>/<hook>/``, z. B. ``/etc/stst/hooks/preCommit/50-clean-build``. Sie
laufen als eigener Prozess, sortiert nach Namen; die Nummerierung steuert die
Reihenfolge (``00-…`` früh, ``99-…`` spät). So können andere Pakete eigene
Beiträge mitbringen.

Sonderfälle einzelner Systeme gehören in Hooks, nicht in den Kern: Er
bleibt so klein genug für ein Review.

+-------------------+----------------------------------------------+----------------------------------------------+
| Hook              | Zeitpunkt                                    | Beispiele                                    |
+===================+==============================================+==============================================+
| ``preMount``      | vor dem ersten Zugriff auf den Store         | Store entschlüsseln, auf ein Gerät warten    |
+-------------------+----------------------------------------------+----------------------------------------------+
| ``postMount``     | Stapel vollständig gemountet                 | Mounts in den Stapel                         |
+-------------------+----------------------------------------------+----------------------------------------------+
| ``onDegraded``    | statt ``postMount``: nur die Generation ist  | Meldung                                      |
|                   | gemountet                                    |                                              |
+-------------------+----------------------------------------------+----------------------------------------------+
| ``onMountFail``   | statt ``postMount``: nichts gemountet        | Meldung                                      |
+-------------------+----------------------------------------------+----------------------------------------------+
| ``preUmount``     | vor allem anderen                            | Dienste anhalten, inneren Stapel abbauen     |
+-------------------+----------------------------------------------+----------------------------------------------+
| ``preDiscard``    | Änderungen vorhanden, kein Commit verlangt   | Änderungen retten                            |
+-------------------+----------------------------------------------+----------------------------------------------+
| ``preCommit``     | vor dem Bau, bei Änderungen oder ``--force`` | Build-Reste entfernen, ``emerge --sync``     |
+-------------------+----------------------------------------------+----------------------------------------------+
| ``postCommit``    | nach jedem verlangten Commit, auch ohne      | Generation sichern, protokollieren           |
|                   | neue Generation                              |                                              |
+-------------------+----------------------------------------------+----------------------------------------------+
| ``postUmount``    | nichts mehr gemountet                        | Store wieder verschließen                    |
+-------------------+----------------------------------------------+----------------------------------------------+
| ``preCheckpoint`` | nur Root-Stapel: vor dem Checkpoint, auch    | Cache von OpenRC prüfen                      |
|                   | bei leerem Upper                             |                                              |
+-------------------+----------------------------------------------+----------------------------------------------+

Reihenfolge beim Aushängen:

#. ``preUmount``.
#. Prüfung: Ist noch ein stst-Stapel darunter gemountet, ist (für einen
   Commit) die gemountete Generation nicht ``current``, oder benutzt jemand den
   Stapel (``busy=``)? Dann Abbruch; außer durch ``preUmount`` ist nichts
   verändert. ``preUmount`` läuft vorher, damit es Dienste anhalten kann.
#. ``preDiscard``, falls Änderungen verworfen werden.
#. Falls ein Commit verlangt ist: ``preCommit``, dann die Hilfsstelle anlegen.
#. Andere Dateisysteme unter dem Stapel aushängen, dann das Overlay. Ist
   etwas davon belegt: Abbruch; der Stapel bleibt mit seinen Änderungen
   gemountet.
#. Falls ein Commit verlangt ist: Bau, ``postCommit``, Hilfsstelle abräumen.
#. Upper und Generation aushängen.
#. ``postUmount``.

``stst commit`` und ``stst discard`` sind ein Aushängen und danach ein
Einhängen, mit allen Hooks und ohne Sonderregeln, auch wenn es nichts zu
committen gibt. Ein Stapel, der schon vollständig gemountet ist, ruft beim
Mounten keine Hooks auf, ebenso wenig ``stst init``.

Regeln:

* Hooks brechen nichts ab; ein Fehler führt zu einer Warnung. Damit braucht
  es kein Rückfallverhalten, und kein Hook kann einen Commit verhindern.
  Bricht stst selbst ab, wird ``preUmount`` nicht zurückgenommen.
* Für zusammengehörige Aktionen in mehreren Hooks ist der Admin
  verantwortlich.
* ``hookdir`` eines Stapels **ersetzt** das allgemeine Verzeichnis
  vollständig, ohne Erbe. Allgemeine Hooks gelten für alle Stapel; ein Hook
  kann nach ``STST_NAME`` filtern.
* Umgebung: ``STST_HOOK``, ``STST_ACTION``, ``STST_NAME``, ``STST_SOURCE``,
  ``STST_TARGET``, ``STST_OPTIONS``, ``STST_GEN``, ``STST_GEN_FILE``,
  ``STST_GEN_OLD``, ``STST_RESULT``, ``STST_DISCARDED``; Bedeutung in
  ``hooks/README.rst``.
* Wie eine Meldung beim Booten ohne Netzwerk verzögert abgesetzt wird, ist
  Sache des Hooks.
* Eine Validierung per Hook ist vorerst nicht vorgesehen; der
  Erweiterungspunkt ist im Code markiert (siehe `Validierung`_).

Root-Stapel
   Er fällt so weit aus dem Rahmen, dass kaum ein Hook ohne Probleme
   umsetzbar ist. Das Einhängen geschieht vor ``init``: Ein hängender Hook
   blockiert den Boot, und Dienste gibt es noch nicht. Ausgehängt wird er
   nie. Der Commit ist erst mit dem Fold fertig, also ebenfalls vor
   ``init``; ein ``postCommit`` ist dort konzeptionell schwer abzubilden.
   Deshalb gibt es vorerst nur ``preCheckpoint``. Vorschläge sind
   willkommen.

Verworfen: Funktions-Hooks
   Idee: Shell-Funktionen gleichen Namens in conf.d, nach dem Vorbild von
   ``netifrc``, nur bei Verwaltung durch OpenRC, nach den Datei-Hooks, damit
   der Admin das letzte Wort hat. Verworfen, weil sie nichts können, was
   Dateien nicht auch können; in ``netifrc`` ist das anders. ``dhcpcd``,
   ``udhcpc``, ``ppp`` und andere arbeiten ebenfalls nur mit Dateien. Ein
   einziger Weg ist leichter zu dokumentieren und gilt für beide
   Verwaltungsarten.

Andere Dateisysteme unter einem Stapel
--------------------------------------

Ein Dateisystem, das unter einem Stapel gemountet ist, verdeckt dort einen
Teil. ``commit.fs`` wählt die Sicht für den Commit und für ``stst init``; die
Schalter ``--one-fs`` und ``--cross-fs`` (auch ``--one-filesystem``,
``--cross-filesystem``) gelten für einen einzelnen Aufruf.

``one`` (Default)
   Der Stapel selbst, mit dem verdeckten Inhalt, ohne den fremden. Der Bau
   liest über einen nicht rekursiven Bind-Mount, der andere Dateisysteme
   nicht zeigt.
``cross``
   Was man sieht: der fremde Inhalt, ohne den verdeckten.

``-one-file-system`` von ``mksquashfs`` taugt dafür nicht: Es zeigt den
verdeckten Inhalt nicht, und auf OverlayFS lässt es alle Dateien weg, weil
sie dort eine andere Gerätenummer melden als ihr Verzeichnis (gemessen mit
4.6.1, Kernel 6.18).

Beim Commit hängt stst sie am Mountpunkt aus, bevor der Bau beginnt. Ist eines
belegt, wird nichts committet. In der Regel zeigt das schon die Vorprüfung;
sonst bleiben schon ausgehängte ausgehängt.

Ein anderer stst-Stapel darunter wird nicht ausgehängt: Er folgt eigenen
Regeln, und ein ``stst discard`` außen könnte innen einen Commit auslösen.

Signaldateien
-------------

Signaldateien liegen in der **Wurzel des Stapels**, also dort, wo der
Admin arbeitet (z. B. ``/usr/src/.stst-commit-once``). Sie werden beim
Aushängen ausgewertet, also beim Shutdown oder mit ``umount.stst``:

``.stst-commit-once``
   Commit beim nächsten Aushängen, auch bei ``commit=manual``. Wird vor
   dem Bau entfernt und gelangt nie in eine Generation, auch nicht bei
   einem manuellen Commit.
``.stst-commit-always``
   Commit bei jedem Aushängen. Wird mitcommittet und gilt damit, solange
   sie in der Generation steckt; entfernt wird sie durch Löschen plus
   Commit.
``.stst-nocommit-once``
   Kein Commit beim nächsten Aushängen, auch bei ``commit=shutdown``.
``.stst-nocommit-always``
   Kein Commit beim Aushängen, solange sie in der Generation steckt. Sie
   unterdrückt auch ihren eigenen Commit; dauerhaft wird sie nur mit einem
   ausdrücklichen ``stst commit``.

Regeln:

* Ein Commit-Wunsch hat Vorrang vor einem Nocommit-Wunsch: Verlorene
  Daten wiegen schwerer als eine ungewollte Generation.
* Ohne andere Änderungen entsteht auch auf ein Commit-Signal hin keine
  neue Generation.
* Es zählen nur Dateien, die dem Eigentümer aus ``signal.owner`` gehören
  (Default ``root``; ``any`` erlaubt alle). Begründung: Beim flüchtigen
  Upper sind Änderungen eines Benutzers bis zum nächsten Boot harmlos;
  erst ein Commit macht sie dauerhaft und erzeugt Schreiblast. Gruppen
  werden erst unterstützt, wenn jemand danach fragt. Fremde
  Signaldateien werden mit einer Warnung ignoriert.
* Die früheren Signaldateien unter ``/run`` und im Store entfallen. Ein
  Stapel, der nie committet werden soll, verwendet ``commit=manual``.


Mountpunkte und Notbetrieb
==========================

Die Generation wird per Default **auf den Mountpoint selbst** gemountet,
das Overlay mit ``lowerdir=<mountpoint>`` darüber. Scheitert das Overlay,
ist am Mountpoint wenigstens die Generation read-only sichtbar, und das
System kann „nach Hause humpeln“. Alle Laufzeitpfade sind konfigurierbar
(``lower=``, ``upper.path=``).

Der Aufbau läuft in Stufen; jede Stufe meldet Erfolg oder Fehler über die
OpenRC-Funktionen ``ebegin``/``eend`` (eingerückt mit ``eindent``), und
ein Fehler bricht den weiteren Aufbau ab:

::

   * Mounting kernel-src staged stack ...
     * Generation 43 (read-only)                        [ ok ]
     * Upper tmpfs at /run/stst/kernel-src              [ ok ]
     * Overlay                                          [ ok ]

Ein Aufbau muss manuell wiederholbar sein: Bereits erreichte Stufen werden
erkannt und mit ``ok`` übergangen. Bleibt der Stapel read-only, ist das
eine Warnung; der Stapel ist benutzbar (``onerror=ro``, Default). Mit
``onerror=fail`` ist es ein Fehler; die Generation bleibt trotzdem
gemountet, ein erneuter Aufbau setzt dort fort.

Ein Commit im laufenden Betrieb wird verweigert, wenn der Stapel belegt
ist, wenn kein Overlay gemountet ist oder wenn die
gemountete Generation nicht ``current`` ist. Nach dem Commit wird der
Stapel auf der neuen Generation neu aufgebaut; der flüchtige Upper ist
damit verworfen.

Auch das Aushängen ist wiederholbar und meldet jede Stufe::

   * Unmounting kernel-src staged stack at /usr/src
     * Checking /usr/src for users ...                  [ ok ]
     * Building generation 00003 ...                    [ ok ]
     ...
     * Unmounting overlay at /usr/src ...               [ ok ]
     * Discarding upper tmpfs at /run/stst/kernel-src/rw ...  [ ok ]
     * Unmounting generation 00003 at /usr/src ...      [ ok ]

Den Stapel erkennt ``umount.stst`` nur an gesicherten Daten: an der
Quelle des Overlays, am Laufzeitdatensatz (Ziel) und am Backing-File des
Loop-Devices. Eine Generation, deren Backing-File nicht im Store liegt,
bleibt gemountet. Nach einem bloßen ``umount`` (das nur das Overlay
aushängt) räumt ``umount.stst`` den Rest auf. Ist das Overlay weg, der
Upper aber nicht leer, verweigert es: Ein Commit ist ohne gemergte Sicht
unmöglich, und Änderungen werden nie stillschweigend verworfen. Auswege
sind ein erneuter Mount (der das Overlay auf den vorhandenen Upper setzt)
oder ausdrücklich ``stst discard``.

Außerhalb von ``openrc-run`` bindet das CLI die Funktionsbibliothek von
OpenRC ein, sofern vorhanden, sonst eine schlichte Ersatzausgabe.


Frontends
=========

Kommando ``stst``
-----------------

Das Bedienwerkzeug für Stapel beider Verwaltungsarten; dasselbe Multicall-Script wie
``mount.stst``. Ein Stapel wird über seinen Namen oder Mountpoint
angesprochen. Für einen gemounteten Stapel gilt der Laufzeitdatensatz,
sonst die ``fstab`` bzw. die Kernel-Kommandozeile oder eine explizite
Definition wie bei ``mount``
(``stst init -o store=squashfs,… <quelle> <ziel>``).

+-------------------------------+------------------------------------------------------+-------------------------------+
| Kommando                      | Wirkung                                              | Bisher                        |
+===============================+======================================================+===============================+
| ``init <stapel> [--clear]``   | erste Generation aus dem vorhandenen Baum erzeugen,  | ``makeImage``                 |
|                               | mit ``--clear`` den Baum danach leeren               |                               |
+-------------------------------+------------------------------------------------------+-------------------------------+
| ``commit <stapel> [--force]`` | Commit im Betrieb, danach Neuaufbau                  | ``squash``                    |
+-------------------------------+------------------------------------------------------+-------------------------------+
| ``discard <stapel>``          | Änderungen verwerfen (Neuaufbau ohne Commit), beim   | ``revert``                    |
|                               | Root-Stapel Anmeldung für den nächsten Shutdown      |                               |
+-------------------------------+------------------------------------------------------+-------------------------------+
| ``info <stapel>``             | Verwalter, Definition, Mount-Zustand, Zeiger,        | ``hasChanges``, ``show``      |
|                               | Änderungen                                           |                               |
+-------------------------------+------------------------------------------------------+-------------------------------+
| ``validate <stapel>``         | ``valid`` auf ``current`` setzen                     | –                             |
+-------------------------------+------------------------------------------------------+-------------------------------+
| ``gc <stapel>``               | Generationen und ``.part``-Reste aufräumen           | –                             |
+-------------------------------+------------------------------------------------------+-------------------------------+
| ``list``                      | bekannte und gemountete Stapel                       | –                             |
+-------------------------------+------------------------------------------------------+-------------------------------+
| ``export-as <format>``        | Definition als Konfiguration ausgeben: ``fstab``     | –                             |
| ``<stapel>``                  | (immer mit ``noauto``), ``confd``; später            |                               |
|                               | ``kernel-cmdline`` für den Root-Stapel. Nur stdout,  |                               |
|                               | stst schreibt nie selbst in die Konfiguration        |                               |
+-------------------------------+------------------------------------------------------+-------------------------------+
| ``checkpoint``, ``maint``,    | spätere Ausbaustufen                                 | ``mnt.system.rw``             |
| ``seal``, ``dump``            |                                                      |                               |
+-------------------------------+------------------------------------------------------+-------------------------------+

Mounten und Aushängen erledigen ``mount`` und ``umount``.

``mount.stst`` und ``umount.stst``
----------------------------------

Helper für ``mount(8)``. Sie werten nur ihre Argumente aus: Quelle, Ziel
und Optionsstring, wie ``mount.nfs`` oder ``mount.cifs``. Damit
funktioniert auch ``mount -t stst -o … <quelle> <ziel>`` ohne
``fstab``-Zeile. Die Quelle des Overlays wird als ``stst:<name>@<gen>``
gesetzt; damit ist jeder Mount in ``/proc/self/mountinfo``
selbstbeschreibend.

Ein Helper hat eine feste Aufrufsignatur; Kommandos wie Commit lassen
sich darüber nicht ausdrücken. Auch ``mount -o remount`` erreicht
``mount.stst`` nicht: ``mount`` sucht den Helper nach dem Typ im
``mountinfo``, also ``mount.overlay`` (mit util-linux 2.39 geprüft).
Mit util-linux kann ``uhelper=stst`` dafür sorgen, dass ``umount`` den
Helper aufruft; das ist Komfort, nicht Basis. Nur ``umount`` aus util-linux
wertet ``uhelper=`` aus, und der Eintrag in ``/run/mount/utab`` entsteht nur,
wenn auch ``mount`` aus util-linux gemountet hat. Busybox ruft beim
Aushängen nie einen Helper auf; dort bleibt ``stst-shutdown`` die Grundlage.

OpenRC-Services
---------------

``stst.<name>`` (Multiplex)
   ``start`` und ``stop`` für Service-Stapel; das Init-Script ist das
   Bedienwerkzeug bei Verwaltung durch OpenRC. Zusatzkommandos, jeweils mit
   Hilfetext über ``description_<kommando>``:

   ``init``, ``init_clear``
      Erste Generation, ohne bzw. mit Leeren des Baums.
   ``commit``, ``commit_force``
      Commit im Betrieb; ``commit_force`` auch ohne Änderungen.
   ``discard``, ``info``, ``validate``, ``gc``
      Wie beim Kommando ``stst``.

   ``status`` bleibt das eingebaute Kommando von ``openrc-run``.
   ``openrc-run`` reicht keine Argumente an Zusatzkommandos durch;
   Varianten sind daher eigene Kommandos.

``stst-shutdown``
   Shutdown-Runlevel, nach ``killprocs`` und ``savecache``, vor
   ``stst-checkpoint`` und ``mount-ro``. Er hängt alle noch gemounteten
   Stapel außer ``/`` aus, innerste zuerst, anhand ihres
   Laufzeitdatensatzes: Commit gemäß ``commit=`` und Signaldateien.
   Stapel, die durch OpenRC verwaltet werden, hängt ihr eigener Dienst
   ``stst.<name>`` aus; ist dessen Stopp gescheitert (Stapel belegt),
   übernimmt ``stst-shutdown`` sie als Rückfallebene, mit Meldung.
   Den Root-Stapel lässt er in Ruhe. Begründung siehe `Dienste im
   Shutdown-Runlevel`_.

``stst-checkpoint``
   Shutdown-Runlevel, nach ``stst-shutdown``, vor ``mount-ro``.
   Checkpoint des Root-Stapels, siehe `Commit des Root-Stapels`_. Hängt
   nichts aus. Nach ``stst-shutdown``, weil ein Store auf ``/`` seine neue
   Generation in den Root-Stapel schreibt.

``stst-validate``
   Default-Runlevel, spät. Setzt ``valid`` für Stapel mit
   ``validate=mount``.

``stst-init``
   ``init=``-Wrapper für den Root-Stapel (siehe unten); gehört zur
   Verwaltung durch mount.

Dienste im Shutdown-Runlevel
----------------------------

Am Quelltext von OpenRC 0.64.3 und im Versuch (Alpine-Paket) geprüft:

* Beim Herunterfahren stoppt OpenRC alle laufenden Dienste und *startet*
  danach die des Shutdown-Runlevels. Dort zählt also ``start``, nicht
  ``stop``.
* Ein Dienst, der schon als gestartet gilt, wird weder gestoppt noch
  gestartet. Deshalb gehören ``stst-shutdown`` und ``stst-checkpoint`` in
  keinen anderen Runlevel, und ``start`` scheitert mit ``return 1``, wenn
  das System nicht herunterfährt.
* ``need localmount``: OpenRC stoppt keinen Dienst, den ein noch zu
  startender braucht. ``localmount`` bleibt also aktiv, die Stapel und
  ihre Stores bleiben bis hierher gemountet. ``mount-ro`` hängt danach
  aus oder schaltet auf read-only. Nebenwirkung: Dienste, die
  ``localmount`` benutzt (``modules``, ``lvm``, ``swclock``), starten
  kurz noch einmal.
* ``want swap``: aus demselben Grund, siehe `Swap beim Herunterfahren`_.

Verworfen:

* Boot-Runlevel mit ``need localmount``: Auf ``stst-shutdown`` verweist
  niemand, es wird daher (alphabetisch spät) als Erstes gestoppt. In jedem
  Fall liegt der Stopp vor ``killprocs``: Ein vergessener Login verhindert
  den Commit, und ``localmount`` verwirft danach die Änderungen.
* ``before '*'``: wirkungslos. ``*`` ist kein Schlüsselwort von OpenRC,
  sondern wird in ``gendepends.sh`` von der Shell zu den Namen in
  ``/etc/init.d`` expandiert; die Anführungszeichen verhindern das.
* ``before *``: erzeugt Zyklen, beim Boot ``cannot start stst-shutdown as
  fsck would not start``.
* ``rc_keyword="-shutdown"`` oder ``no_umounts`` in
  ``/etc/conf.d/localmount``: funktioniert, ist aber eine fremde
  Konfigurationsdatei. Fehlt die Zeile, gehen Änderungen still verloren.

Swap beim Herunterfahren
------------------------

Anlass: Der Upper des Root-Stapels lag teilweise im Swap. OpenRC stoppt den
Dienst ``swap`` vor dem Shutdown-Runlevel; ``swapoff`` holte den Upper in den
RAM zurück, er passte gerade noch hinein, und der OOM-Killer beendete
``mksquashfs``. Die Änderungen der Sitzung waren verloren.

Lösung: ``want swap`` in ``stst-shutdown`` und ``stst-checkpoint``. OpenRC
stoppt beim Herunterfahren keinen Dienst, den ein noch zu startender mit
``need`` oder ``want`` braucht. ``want`` statt ``need``, weil es ohne Swap
nicht scheitert. Nebenwirkung: Ein ``swap``, das in keinem Runlevel steht,
wird beim Herunterfahren gestartet; ``noauto`` in der ``fstab`` hält den Swap
dann aus.

Eine Swap-Datei hielte danach ihr Dateisystem für ``mount-ro`` belegt. Der
letzte stst-Dienst stoppt deshalb ``swap``, aber nur, wenn ``/proc/swaps``
eine Datei nennt (``stackSwapFilesStop``). Der letzte ist ``stst-checkpoint``,
oder ``stst-shutdown``, wenn ``stst-checkpoint`` nicht im Shutdown-Runlevel
steht. ``--nodeps`` ist nötig: Der Aufrufer braucht selbst ``swap``, und
OpenRC wartete sonst auf ihn, bis nach 60 s die Wartezeit abläuft.

Gemessen in einer virtuellen Maschine (Alpine 3.25, OpenRC 0.64.3, 256 MB RAM,
davon 214 MB nutzbar; Swap-Partition, wenn nicht anders genannt):

+--------------------------------------+-------------------------------------+
| Fall                                 | Ergebnis                            |
+======================================+=====================================+
| bisher, Upper 170 MB                 | ``mksquashfs`` beendet, kein Delta  |
+--------------------------------------+-------------------------------------+
| ``want swap``, Upper 170 MB          | Delta geschrieben und gefaltet      |
+--------------------------------------+-------------------------------------+
| ``want swap``, Upper 300 MB          | Delta geschrieben                   |
+--------------------------------------+-------------------------------------+
| Swap-Datei, ohne Stopp               | ``mount-ro`` scheitert, Journal     |
|                                      | offen                               |
+--------------------------------------+-------------------------------------+
| Swap-Datei, Stopp nach dem           | sauber ausgehängt; 1 s, ohne        |
| Checkpoint                           | ``--nodeps`` 61 s                   |
+--------------------------------------+-------------------------------------+
| ``swapoff`` nach dem Checkpoint,     | OOM-Killer beendet ``swapoff``, das |
| Upper 300 MB                         | Delta ist sicher                    |
+--------------------------------------+-------------------------------------+

Nicht geprüft: zram, Swap auf LVM oder dm-crypt, Gentoo, RPi.

Falle beim Nachmessen: QEMU ohne KVM bleibt unter Speicherdruck manchmal
minutenlang in ``clear_highpages_kasan_tagged`` stehen, weil es eine einzelne
Seite nur mit wenigen Bytes pro Sekunde nullt. Vermutlich eine Eigenheit des
Emulators bei wiederverwendeten Codeseiten, kein Fehler von ``mksquashfs``.

Verworfen:

* ``use swap``: verhindert den Stopp nicht. OpenRC schaltet den Swap ab und,
  wenn er in ``boot`` steht, vor dem Checkpoint wieder ein. Das ``swapoff``
  dazwischen ist gerade die gefährliche Phase.
* ``stop_pre`` mit ``return 1`` in ``/etc/conf.d/swap``: hält den Swap, meldet
  aber jedes Mal einen Fehler und ist eine fremde Konfigurationsdatei. Fehlt
  es, gehen Änderungen verloren.
* ``mksquashfs`` mit wenig Speicher (``-processors 1 -mem 16M``) *statt* Swap:
  Einen Upper, der nicht in den RAM passt, rettet das nicht. Als Ergänzung
  siehe `mksquashfs mit wenig Speicher`_.
* ``swapoff -a`` statt des Dienstes: OpenRC kennt dann den Zustand von
  ``swap`` nicht, und Anpassungen in ``/etc/conf.d/swap`` wirken nicht.
* Swap auch bei Partitionen stoppen: ohne Nutzen, bei großem Upper langsam und
  mit OOM-Meldung.
* Den Upper des Root-Stapels nach dem Versiegeln freigeben, damit ``swapoff``
  immer gelingt. Das Overlay auf ``/`` benutzt ihn weiter, ebenso OpenRC und
  Init. Gemessen mit 120 MB im Upper:

  +-----------------------------+----------+----------------------------------+
  | Methode                     | Speicher | Rest des Shutdowns               |
  |                             | frei     |                                  |
  +=============================+==========+==================================+
  | ``umount /.stst-mnt/rw``    | nein     | normal                           |
  +-----------------------------+----------+----------------------------------+
  | Dateien löschen             | nein     | normal; mit ersetztem ``musl``   |
  |                             |          | und ``busybox`` im Upper         |
  |                             |          | scheitert ``mount-ro``           |
  +-----------------------------+----------+----------------------------------+
  | löschen, ``drop_caches``    | ja       | wie beim Löschen                 |
  +-----------------------------+----------+----------------------------------+
  | Dateien auf 0 kürzen        | ja       | mit ersetztem ``musl``: „Exec    |
  |                             |          | format error“, ``mount-ro``      |
  |                             |          | läuft nicht mehr                 |
  +-----------------------------+----------+----------------------------------+

  Eine Schicht unter einem gemounteten Overlay zu ändern, ist laut
  Kernel-Dokumentation undefiniert. Nach einem Update liefen neue Programme
  neben alten. Ein hängender Shutdown wiegt schwerer als ein Journal-Replay.

mksquashfs mit wenig Speicher
-----------------------------

Scheitert ``mksquashfs``, folgt ein zweiter Versuch mit ``-processors 1
-single-reader -mem 16M`` (``coreMksquashfs``), für Generationen und Deltas.
Grundsatz: Ein langsamer Commit ist besser als verlorene Änderungen. Er hilft
in zwei Fällen:

* **OOM-Killer** (Exit-Code 137). Gemessen mit Alpines ``mksquashfs`` 4.7.5 und
  ``xz`` in einer Speicher-Cgroup von 214 MB ohne Swap; der tmpfs zählt mit,
  der erste Aufruf mit vier Threads und ``-mem 53M`` wie auf einem System mit
  256 MB und vier Kernen:

  +------------------+--------------------------+--------------------------+
  | Upper            | Standard                 | sparsam                  |
  +==================+==========================+==========================+
  | 175 MB           | 3 von 3, 17 s            | 3 von 3, 25 s            |
  +------------------+--------------------------+--------------------------+
  | 185 MB           | 0 von 3                  | 3 von 3, 26 s            |
  +------------------+--------------------------+--------------------------+
  | 195 MB           | 0 von 3                  | 0 von 3                  |
  +------------------+--------------------------+--------------------------+

  Der Gewinn ist also schmal; bei mehr hilft nur Swap. Gemessen auf zwei
  Kernen, auf vier ist der Abstand in der Zeit vermutlich größer.
* **Zu kleine Caches** (Exit-Code 1). ``mksquashfs`` nimmt ein Viertel des RAM.
  Version 4.7 verlangt für ihre acht Leser je nach Blockgröße mehr: 64 MB bei
  ``-b 512K``, 128 MB bei ``-b 1M``. ``squashfs.opts=-b|1M`` scheitert deshalb
  auf 512 MB RAM immer, auch ohne Speichermangel. Mit ``-single-reader``
  genügen 16 MB.

Der zweite Versuch folgt auf jeden Fehler außer einem Abbruch durch ein anderes
Signal (Strg-C). Die Ursache aus den Meldungen von ``mksquashfs`` zu lesen, wäre
zerbrechlich; ist der Datenträger voll, scheitert er eben zweimal. Von Anfang
an sparsam aufzurufen, kostete bei jedem Commit Zeit.

Grenze: Der OOM-Killer kann statt ``mksquashfs`` auch die Shell des Dienstes
treffen. Dann gibt es keinen zweiten Versuch.

Konsole
-------

Mit ``console=<tty>`` startet das Alpine-Initramfs Init über ``switch_root
-c /dev/<tty>``. Beendet ``killprocs`` das ``getty`` auf demselben tty,
legt der Kernel dort auf (``vhangup``): Alle offenen Deskriptoren sind tot,
auch die von Init, und der Shutdown-Runlevel ist nicht mehr zu sehen.
``/dev/console`` ist davon ausgenommen. ``stst-init`` verbindet deshalb Init
mit ``/dev/console``, wenn die Standardausgabe ein Terminal ist (Stapel,
Wartung und Rückfall; nicht bei ``stst=off``, das nichts tut).


Root-Stapel und Bootkette
=========================

Grundprinzip
------------

``stst-init`` ist eine Stufe **nach** dem Root-Mount und arbeitet
unabhängig davon, wer das Root gemountet hat:

Ohne Initramfs
   Der Kernel mountet ``root=`` und startet das Programm aus ``init=``.

Mit Initramfs
   Das Initramfs mountet das Root, wechselt per ``switch_root`` und
   startet das Programm aus ``init=`` (dracut, initramfs-tools, Alpine
   ``mkinitfs``) bzw. ``real_init=`` (genkernel).

In beiden Fällen läuft ``stst-init`` als PID 1 mit einem echten
Dateisystem als Wurzel. ``pivot_root`` ist damit zulässig, und der Ablauf
ist identisch. stst lässt sich so jedem System hinzufügen, ohne ein
vorhandenes Initramfs zu verändern.

Ablauf
------

Am RPi (Alpine, ``mkinitfs``, Root auf LVM) geprüft: Das Initramfs reicht
``init=`` durch, und Parameter mit Punkt (``stst.*``) kommen nicht als
Umgebung bei ``init`` an, Parameter ohne Punkt schon. ``stst-init`` liest
deshalb ``/proc/cmdline``. ``/run`` ist beim Start noch nicht gemountet.

#. ``/proc`` mounten, falls nötig, und ``/proc/cmdline`` auswerten.
#. Läuft ``stst-init`` nicht als PID 1: Abbruch mit Meldung.
#. Bei ``stst=off`` (Alias ``overlay=disable``) und ohne ``stst.root=``:
   stst hält still, siehe `Betriebsarten`_. Ein selbst gemountetes
   ``/proc`` wieder aushängen und sofort das ursprüngliche Init starten.
   Die Wurzel bleibt so, wie ``ro``/``rw`` auf der Kernel-Kommandozeile es
   bestimmt.
#. Wartende Deltas falten, siehe `Commit des Root-Stapels`_. Bei
   ``stst.mode=maint`` danach das ursprüngliche Init wie bei ``stst=off``
   starten.
#. Fehlende Module laden (``overlay``), nur als Versuch.
#. Das Root-Dateisystem read-only machen (``mount -o remount,ro /``,
   also den Superblock, nicht nur den Mount), siehe `Untere Schicht
   read-only`_.
#. Unter ``/.stst-mnt`` einen kleinen tmpfs als Behälter mounten. Darin:

   ``lower``
      Die Wurzel per Bind, ``remount,bind,ro`` (in ``init-overlay``
      fehlte das, ``robase`` war beschreibbar sichtbar).
   ``rw``
      Der Upper: ein eigener tmpfs mit ``upper.opts``, darin ``upper/``
      und ``work/``.
   ``merged``
      Das Overlay mit Quelle ``stst:root@plain``. Ist ein Fold
      gescheitert, liegen die noch nicht gefalteten Deltas als weitere
      untere Schichten darüber (``lowerdir=delta.N:…:delta.1:lower``).

#. Alle übrigen Mounts der alten Wurzel (``/dev``, ``/proc``, ``/sys``,
   ``/usr`` …) per ``mount --rbind`` ins Overlay übernehmen. Kopieren
   statt Verschieben: Die Werkzeuge in einem eigenen ``/usr`` bleiben bis
   zum Wechsel und für einen Rückbau benutzbar; das Aushängen der alten
   Wurzel nach ``pivot_root`` löst die Originale. ``/run`` als tmpfs
   anlegen (``STST_RUNSIZE``), falls keiner da ist,
   und den Laufzeitdatensatz schreiben (``managed-by stst-init``,
   ``defined-by kernel cmdline``).
#. ``lower`` und ``rw`` nach ``/.stst-mnt/`` der neuen Wurzel verschieben.
#. ``pivot_root . .stst-mnt/old``, die alte Wurzel lazy aushängen und
   ``exec chroot . <init> <argumente>``. PID 1 bleibt erhalten.

Nach dem Boot sind ``/.stst-mnt/lower`` (das ursprüngliche Root,
read-only) und ``/.stst-mnt/rw`` (der Upper) zur Diagnose sichtbar.
``/.stst-mnt`` muss auf dem Root-Dateisystem als leeres Verzeichnis
existieren; ``stst-init`` legt es an, solange die Wurzel noch beschreibbar
ist, ``make install`` ebenfalls.

Alle Mounts von ``stst-init`` laufen mit ``mount -n``: Die Wurzel ist
read-only und ``/run`` fehlt noch, util-linux ``mount`` meldet sonst einen
Fehler beim Schreiben von ``/run/mount/utab``, obwohl der Mount gelang.

Scheitert ein Schritt vor dem Wechsel, baut ``stst-init``
das Erreichte zurück, stellt den ursprünglichen ``ro``/``rw``-Zustand der
Wurzel wieder her und folgt ``stst.onerror=``. Jede Stufe meldet sich auf
der Konsole und zusätzlich über ``/dev/kmsg``, also auch in ``dmesg``.

Untere Schicht read-only
------------------------

Mit aktivem stst ist das sichtbare ``/`` das Overlay und beschreibbar
(oder mit ``upper=none`` read-only). Die untere Schicht, also das
ursprüngliche Root-Gerät, mountet ``stst-init`` immer read-only, auch
wenn die Kernel-Kommandozeile ``rw`` verlangt:

* OverlayFS verbietet Änderungen an der unteren Schicht, solange das
  Overlay gemountet ist.
* Nur ein read-only eingehängtes Dateisystem übersteht Stromausfälle
  sicher.

Ohne aktives stst (``stst=off``, ``stst.mode=maint``, kein
``stst.root=``) gilt die Kernel-Kommandozeile unverändert.

Jedes Schreiben in eine beschreibbare untere Schicht (``plain``,
``writable``) muss diese vorübergehend ``rw`` mounten und danach wieder
``ro``. Beim Root-Stapel geschieht das nur an zwei Stellen: beim
Checkpoint im Shutdown (eine neue Datei) und beim Fold in ``stst-init``,
bevor das Overlay gemountet ist. Die untere Schicht wird also nie unter
einem gemounteten Overlay verändert, siehe `Commit des Root-Stapels`_.

Betriebsarten
-------------

Aktiv (``stst.root=<optionen>``)
   Wartende Deltas falten, Stapel aufbauen, ursprüngliches Init starten.
``stst.mode=maint``
   Alles Wartende zu Ende führen (Fold, später auch Checkpoint-Reste),
   dann das ursprüngliche Init ohne Stapel auf der Wurzel starten, mit
   ``ro``/``rw`` gemäß Kernel-Kommandozeile. Der empfohlene Weg für
   Wartung, Updates und Paketinstallation.
``stst=off``
   Notfall, nicht für den regelmäßigen Gebrauch. stst hält vollständig
   still: kein Fold, kein Löschen, kein Umbenennen, auch wartende Deltas
   bleiben unberührt. Gedacht für Reparaturen, das Vergrößern eines
   Dateisystems und Ähnliches. Wer danach wieder aktiv bootet, bekommt
   die wartenden Deltas gefaltet, auch über inzwischen gemachte
   Änderungen hinweg; das ist zu dokumentieren.
Ohne ``stst.root=`` bzw. ohne ausreichende Parameter
   Wie ``stst=off``. Bewusst einfach gehalten; die Benutzerdokumentation
   beschreibt das Verhalten.

Die ``fstab`` beschreibt das Root-Gerät so, wie es ohne stst gemountet
ist (Wartung, ``stst=off``, Rückfall). Dieser Stand ist die Referenz zum
„nach Hause humpeln“; der aktive Stapel ist eine Schicht darüber, definiert
allein durch die Kernel-Kommandozeile. Eine stst-Zeile für ``/`` gehört
nicht in die ``fstab``. ``stst-init`` prüft das nicht; der Hinweis steht
in der Benutzerdokumentation. Bei aktivem Stapel remountet OpenRC ``/``
gemäß ``fstab`` beschreibbar; das trifft das Overlay, der Superblock der
unteren Schicht bleibt ``ro`` (am RPi geprüft).

Fernziel: Änderungen am Root-Dateisystem „offline“, also in der Phase
von ``stst-init`` vor dem Overlay, ohne separates Boot-Medium, etwa eine
Shell oder ein Hook an dieser Stelle.

Commit des Root-Stapels
-----------------------

Das Root-Overlay lässt sich im laufenden System nicht aushängen: Jeder
Prozess, auch PID 1, hat dort seine Wurzel und seine Programme. Die
untere Schicht darf unter dem gemounteten Overlay nicht verändert werden
(das Verhalten des Overlays wäre undefiniert). Der Commit wird deshalb
geteilt, nach dem Vorbild der verzögerten Merges von LVM:

Checkpoint beim Shutdown
   Der Upper wird als Delta auf die untere Schicht gesichert. Das ist ein
   Schreibvorgang mit einer einzigen neuen Datei, mit ``.part``, ``sync``,
   ``rename``, ``sync`` atomar.
Fold beim nächsten Boot
   ``stst-init`` faltet die Deltas in die untere Schicht, bevor das
   Overlay gemountet ist und bevor ein Dienst läuft. Mit voller Kontrolle,
   ohne undefiniertes Verhalten.

Für ``plain`` ist der Fold eine Änderung an Ort und Stelle (siehe
`Begriffe`_): nicht atomar, aber wiederholbar. Das Delta selbst ist das
Journal; es wird erst gelöscht, wenn der Fold vollständig und
synchronisiert ist.

Namensraum
   Alle Namen ``/.stst-*`` auf der Wurzel gehören stst. Sie kommen nie in
   ein Delta und werden nie gefaltet:

   ``/.stst-mnt``
      Montagebereich (siehe `Ablauf`_).
   ``/.stst-delta.<seq>``
      Delta, ``<seq>`` fünfstellig wie Generationsnummern, aufsteigend.
      Format nach ``delta.format``; zuerst nur SquashFS.
   ``/.stst-delta.<seq>.part``
      Delta im Entstehen; ``stst-init`` entfernt Reste.
   ``/.stst-delta.<seq>.checksum``
      Markierung: Dieses Delta kommt von ``stst commit / --force``, der
      Fold vergleicht Inhalte (``fold.checksum=auto``). Wird vor dem Delta
      geschrieben und mit ihm gelöscht; eine Markierung ohne Delta
      entfernt ``stst-init``.
   ``/.stst-tmp/``
      Zwischendateien von ``rsync`` beim Fold (``--temp-dir``), im selben
      Mount wie das Ziel, damit ``rename`` ersetzt.

   Ausnahme sind die Signaldateien ``/.stst-commit-always`` und
   ``/.stst-nocommit-always``: Sie kommen ins Delta und werden gefaltet,
   auch ihr Löschen. Die ``-once``-Varianten gelten nur für eine
   Sitzung und liegen in deren Upper; der Checkpoint entfernt sie. In der
   Wartung angelegt, landen sie im Root-Dateisystem, wo es nichts zu
   committen oder zu verwerfen gibt: ``stst-init`` löscht sie bei jedem
   Start (``stacked`` und ``maint``), außer mit ``stst=off`` und auf einem
   beschädigten Dateisystem.

Checkpoint (Dienst ``stst-checkpoint`` im Shutdown-Runlevel)
   #. Zeitpunkt: nach ``killprocs`` und ``savecache``, vor ``mount-ro``.
      Es schreibt niemand mehr in den Upper; der OpenRC-Cache von
      ``savecache`` ist schon enthalten.
   #. Entscheiden, ob ein Delta entsteht, in dieser Reihenfolge:

      * Anmeldung ``/run/stst/<name>/request`` von ``stst commit /`` oder
        ``stst discard /``; der letzte Befehl gilt.
        ``once`` verlangt einen Checkpoint, ``force`` erzwingt ihn auch
        ohne Änderungen (dann ein leeres Delta, mit Meldung) und markiert
        ihn für den Inhaltsvergleich. ``discard`` verhindert ihn, ohne
        ``preCheckpoint``. Eine Anmeldung schlägt ``commit=`` und alle
        Signaldateien.
      * Signaldateien, wie bei allen Stapeln.
      * ``commit=shutdown``.

      Ohne Änderungen und ohne ``force`` kein Delta.
   #. Upper direkt lesen (``/.stst-mnt/rw/upper``), nie durch das Overlay.
      Das setzt voraus, dass ``localmount`` beim Herunterfahren
      ``/.stst-mnt`` nicht aushängt; dafür sorgt ``need localmount`` (siehe
      `Dienste im Shutdown-Runlevel`_). Sonst ist der Upper nur noch im
      Overlay erreichbar.
   #. Nächste freie ``<seq>`` bestimmen, untere Schicht ``rw``.
   #. ``mksquashfs`` des Uppers ohne ``/.stst-*`` und ohne Signaldateien
      mit ``-once`` nach ``/.stst-delta.<seq>.part``. Bei ``force`` die
      Markierung ``/.stst-delta.<seq>.checksum`` anlegen. ``sync``.
   #. ``rename`` auf ``/.stst-delta.<seq>``, ``sync``.
   #. Untere Schicht wieder ``ro``.

   Ist der Platz zu knapp, wird der Checkpoint verweigert und gemeldet;
   die Änderungen der Sitzung gehen dann verloren wie ohne Commit.

Fold (in ``stst-init``)
   Vorgabe: Der Fold bildet keine Overlay-Logik nach. OverlayFS zeigt den
   beabsichtigten Stand, ``rsync`` in einer festen Konfiguration gleicht
   die untere Schicht daran an. Der Fold geht über den ganzen Baum; dass
   der Boot dafür Zeit braucht, ist ausdrücklich akzeptiert. ``rsync`` ist
   ein notwendiger Begleiter wie ``mksquashfs``.

   #. Reste ``/.stst-delta.*.part`` und ``/.stst-tmp/`` entfernen; die
      Wurzel ``rw``.
   #. Unter ``/.stst-mnt`` (tmpfs):

      ``w``
         die Wurzel per Bind, ohne Untermounts, beschreibbar
      ``.stst-delta.<seq>``
         jedes wartende Delta, read-only
      ``view``
         OverlayFS read-only, alle Deltas über ``w``
         (``lowerdir=delta.N:…:delta.1:w``)

      ``w`` liegt zusätzlich per Bind auf ``view/.stst-mnt``, ``/proc``
      auf ``view/proc`` (ältere musl-Versionen brauchen für ``chmod``
      ``/proc/self/fd``, etwa Alpine 3.12). Vom Abgleich ist ``/proc``
      ausgenommen.
   #. ``rsync`` auswählen, bevor etwas geändert wird. Vorgabe: das aus der
      Sicht, denn sie ist der beabsichtigte Stand mit den neuesten Updates
      und den passenden Bibliotheken; ``rsync`` darf auch nur in einem
      Delta liegen. Geprüft wird mit ``rsync --version`` im ``chroot``.
      Rückfall ist das ``rsync`` der Wurzel, etwa wenn ein Delta es
      löscht. Fehlt es ganz, beginnt der Fold nicht, und die Meldung sagt
      das auch. Restrisiko: ein ``rsync`` in der Sicht, das startet und
      dann versagt; akzeptiert, dafür gibt es Wartung und ``stst=off``.
   #. ``rsync`` von ``view`` nach ``w``, alle Deltas in einem Durchgang::

         chroot /.stst-mnt/view \
         rsync --fsync -aHAXx --numeric-ids --delete --force \
               --temp-dir=/.stst-mnt/.stst-tmp \
               --include='/.stst-commit-always' \
               --include='/.stst-nocommit-always' --exclude='/.stst-*' \
               --exclude=/proc / /.stst-mnt/

      ``--fsync`` (ab rsync 3.2.4): Jede Datei liegt auf dem Medium, bevor
      sie an ihren Platz umbenannt wird. Ohne das kann ein Stromausfall
      Dateien mit richtigem Namen, richtiger Größe und Zeit, aber ohne
      Inhalt hinterlassen. Mit f2fs in der Simulation nachgewiesen: Waren
      ``musl`` oder ``busybox`` betroffen, startete das System nicht mehr;
      bei anderen Dateien hielt die Schnellprüfung des nächsten Folds sie
      für fertig, und das Delta mit dem guten Inhalt wurde gelöscht. Ein
      älteres ``rsync`` führt zu einer Warnung.
      ``-aHAX``: alles, mit harten Links, ACLs und Xattrs (OverlayFS
      verbirgt seine eigenen ``trusted.overlay.*`` in der Sicht).
      ``--numeric-ids``: Eigentümer als Zahlen. ``--delete --force``:
      löschen, was die Sicht verdeckt, auch Verzeichnisse. ``--temp-dir``
      im selben Mount wie das Ziel: neue Dateien entstehen dort und kommen
      per ``rename`` an ihren Platz, Reste eines Absturzes bleiben aus dem
      Baum. Derselbe Mount ist nötig: ein ``rename`` zwischen zwei Mounts
      desselben Dateisystems scheitert. ``-x`` ist eine Absicherung; Sicht
      und Ziel haben keine Untermounts. ``/.stst-*`` bleibt unberührt.
   #. ``sync``, alles aushängen, die Deltas löschen, ``sync``.
   #. ``stst-init`` startet sich selbst neu (``rootRestart``) und setzt die
      Wurzel dann wieder in ihren ursprünglichen Zustand (``ro``/``rw``).
      Hat der Fold ``busybox`` oder ``musl`` ersetzt, läuft Prozess 1 noch
      mit den gelöschten Dateien, und der Kernel verweigert ``remount,ro``
      (``EBUSY``); der Stapel ließe sich nicht aufbauen. Es wartet dann kein
      Delta mehr, also geschieht das nur einmal.

   Die untere Schicht wird hier unter einem gemounteten Overlay verändert.
   Das ist tragfähig, weil ``rsync`` in ``w`` nur Einträge ändert, die die
   Sicht verdeckt: Ersetztes zeigt sie aus dem Delta, Gelöschtes versteckt
   ein Whiteout, der alte Inhalt eines Opaque-Verzeichnisses ist
   unsichtbar. Was die Sicht aus ``w`` liest, bleibt unverändert. Geschrieben
   wird direkt in ``w``, nicht durch die Sicht. Caches müssen nicht eigens
   geleert werden: Mit dem Aushängen der Sicht verschwinden ihre Caches,
   und der Stapel wird danach frisch aufgebaut. ``t-delta`` prüft das:
   Nach dem Fold gleicht der Baum der Sicht von vorher, und die Sicht hat
   sich während des Folds nicht verändert.

   Der Fold ist wiederholbar. Ein Stromausfall mitten im Fold führt beim
   nächsten Boot zu einem neuen Durchgang, der dort weitermacht, wo Baum
   und Sicht noch abweichen.

   Zweiter Durchgang (``deltaFoldFiles``): ``rsync`` vergleicht Dateien
   nach Größe und Zeit. Eine Datei, deren Inhalt sich bei gleicher Größe
   und gleicher Zeit geändert hat, würde übersehen und mit dem Delta
   gelöscht. Das kommt vor: SquashFS speichert nur ganze Sekunden, und auf
   Geräten ohne Uhr springt die Zeit nach einem Stromausfall zurück.
   Deshalb vergleicht ein zweiter Lauf die Inhalte (``--checksum``), aber nur
   für die Dateien in den Deltas (``--files-from``). Alle anderen zeigt die
   Sicht ohnehin aus ``w``; dort gibt es nichts zu übertragen. Dateien, die
   ein späteres Delta verdeckt, fallen vorher aus der Liste.

   Option ``fold.checksum``, welche Inhalte der Fold vergleicht:

   ``auto`` (Default)
      Die Dateien in den Deltas (zweiter Durchgang). Trägt ein wartendes
      Delta die Markierung ``.checksum``, kommt es also von ``stst commit /
      --force``, dann wie ``on``.
   ``on``
      Das ganze Root, bei jedem Fold (``--checksum`` im ersten Durchgang).
      Überträgt nicht mehr als ``auto``, liest aber alle Daten einmal.
   ``off``
      Keine, auch nicht nach ``--force``; nur Größe und Zeit. Hier bleibt
      die Lücke: Eine Datei, die sich nur im Inhalt geändert hat, wird
      übersehen, und ihre neue Fassung verschwindet mit dem Delta.

   Vorgeschichte: Bis zum Feldtest verglich ``auto`` nur nach ``--force``.
   Die Annahme war, dass Inhalte bei gleicher Größe und Zeit nur mit Absicht
   geändert werden. Die zurückspringende Uhr widerlegt sie, und der Vergleich
   nur der Dateien in den Deltas ist billig.

   Siehe auch „Sicherheitsbetrachtung zur Schnellprüfung“ weiter unten.

   ``stst commit /`` auf dem Root-Stapel committet nicht sofort, sondern
   meldet einen Checkpoint für den nächsten Shutdown an; damit ist
   ``commit=manual`` beim Root-Stapel sinnvoll. Die Anmeldung liegt in
   ``/run`` und geht mit einem Stromausfall verloren, zusammen mit den
   Änderungen. Ein weiteres ``stst commit /`` stuft ``force`` nicht auf
   ``once`` herab. Fehlt ``stst-checkpoint`` im Shutdown-Runlevel, warnt ``stst commit``.
   ``stst info /`` zeigt die Anmeldung (``requested``).

   ``stst discard /`` ist das Gegenstück (Architektenentscheidung): Es meldet
   für den nächsten Shutdown an, dass kein Checkpoint entsteht. Zwischen
   ``commit`` und ``discard`` gewinnt der letzte Befehl, denn beide sind
   ausdrückliche Wünsche des Admins. Bedeutung und Vorrang der
   Signaldateien untereinander bleiben unverändert. Im Betrieb lässt
   sich der Upper nicht verwerfen: ``umount /`` meldet zwar Erfolg, der
   Kernel macht das Overlay dabei aber nur read-only. Der Stapel verlöre
   den Mount des Uppers und seinen Laufzeitdatensatz, die Änderungen
   blieben sichtbar und im RAM. Aus demselben Grund lehnt
   ``umount.stst /`` den Root-Stapel immer ab.

   Umsetzung: ``deltaFold`` in ``lib/stst/delta.sh``, Ablauf in
   ``rootFold`` (``lib/stst/root.sh``). Benötigt ``rsync``,
   ``mksquashfs``, ``loop`` und ``squashfs``.

   ``redirect_dir=off,metacopy=off`` sind für den Root-Stapel Pflicht:
   Nur dann enthält der Upper vollständige Dateien, und die Deltas sind
   als Schichten ohne Verweise lesbar.

Checkpoint in eine Zwischenstufe (später)
   Für mehrstufige Stapel gilt dasselbe Prinzip, siehe `Mehr als drei
   Stufen`_: zwei Overlays nebeneinander, ``rsync`` vom laufenden Stapel in
   ein privates Overlay, dessen Upper das neue Delta ist; dieses schreibt
   Löschungen selbst als Whiteouts. stst kennt die Semantik von OverlayFS
   an keiner Stelle selbst.

Scheitert der Fold
   (defektes Delta, Platte voll) bleiben alle Deltas liegen. Die untere
   Schicht ist dann in einem gemischten Zustand. ``stst-init`` baut den
   Stapel trotzdem auf, mit den Deltas als untere Schichten über
   ``lower``, genau wie die Sicht beim Fold. Die Deltas verdecken, was der
   Fold halb erledigt hat. Die laufende Sicht ist damit der beabsichtigte
   Stand, und die untere
   Schicht wird weiterhin nur im Fold beschrieben. Der nächste Checkpoint
   legt ein weiteres Delta an, der nächste Boot versucht den Fold erneut.
   Meldung auf Konsole und in ``dmesg``. ``stst.onerror`` gilt nur, wenn
   der Aufbau des Stapels selbst scheitert.

   Bei ``stst.mode=maint`` gibt es keinen Stapel, der die Deltas
   aufnehmen könnte. Scheitert dort der Fold, startet das Init auf der
   gemischten unteren Schicht, mit deutlicher Meldung; die Reparatur ist
   Aufgabe der Wartung. Ein späterer Fold der verbliebenen Deltas
   überschreibt Änderungen aus dieser Wartung; das ist zu dokumentieren.

Platz
   Spitze beim Fold: die komprimierten Deltas, die entpackten Änderungen
   und die größte einzelne Datei. Das ist dieselbe Größenordnung wie bei jedem
   Commit auf einem gemeinsamen Volume und wird dokumentiert, nicht
   geprüft.

Prüfsummen
   Keine eigenen. SquashFS hat keine Prüfsummen über die Daten;
   schleichende Fehler sind Sache des Volumes (RAID o. ä.). Ein solcher
   Fehler zeigt sich als gescheiterter Fold, und der Stapel läuft mit dem
   Delta als Schicht weiter.

Begründung der Vorgaben
   Vorgaben des Architekten für Checkpoint und Fold:

   * Wir härten ein Root-Dateisystem, weil ein Stromausfall
     wahrscheinlicher ist als ein geordnetes Herunterfahren. Das ist nur
     ein möglicher Einsatzfall, aber der offensichtlichste und der
     Treiber des Projekts. Eine etwas längere Bootzeit, weil der Boot den
     Commit vollendet, ist deshalb eine Wahl, kein Hindernis.
   * Systeme, bei denen das Festschreiben und Versiegeln des Roots im
     Vordergrund steht, laufen eher mit ``commit=manual``. Dort ist der
     Fold im Boot selten und wieder eine Wahl. Wer es als Hindernis sieht,
     ist eingeladen, Verbesserungen vorzuschlagen; stst ist Open Source.
   * Klein ist schön: Es wird nur so knapp implementiert, wie Features und
     Funktion es verlangen. Eine Nachbildung von Eigenschaften von
     OverlayFS beim Fold fällt klar aus diesem Rahmen. Der
     Inhaltsvergleich ist eine Option, nicht der Default: Er zielt auf die
     Zuverlässigkeit des Datenträgers oder darauf, den Benutzer vor
     eigenen Fehlern zu schützen.
   * Ein Fold im Boot, bevor ``init`` läuft, schließt Races aus, die wir
     nicht selbst implementieren: Das System läuft noch nicht, es sind
     sicher nicht mehrere Benutzer aktiv. Wir haben die volle Kontrolle,
     und auch hier gilt: klein ist schön.
   * ``commit=shutdown`` ist dabei kein Gegensatz zur Schonung des
     Flash-Speichers: Alle Schreibvorgänge gehen in den RAM, und erst ein
     geordneter Neustart schreibt sie gesammelt. Auf lange laufenden
     Systemen ist dieser Neustart ein Wartungsvorfall und eine bewusste
     Wahl des Admins. Beide Werte sind gleichwertige Betriebsarten; die
     Benutzerdokumentation stellt sie ohne Empfehlung nebeneinander.
   * Die Systeme sind für lange Laufzeiten ausgelegt; sonst wäre ein
     Stromausfall nicht wahrscheinlicher als ein geordneter Neustart.
     Einige Minuten Bootzeit sind im Verhältnis zu Tagen oder Monaten
     Laufzeit unerheblich und kein Diskussionsthema für den Admin.

Sicherheitsbetrachtung zur Schnellprüfung
   Wer Dateiinhalte ändert, ohne Größe oder Zeit zu ändern, hat entweder
   gute Gründe oder ist ein Angreifer, wenn nicht nur die Uhr falsch ging.
   Für einen Angreifer hat die Schnellprüfung nach Größe und Zeit drei
   Seiten; welche davon gelten, hängt von ``fold.checksum`` ab. Die Analyse
   steht hier offen: Sicherheit durch Verschweigen ist keine; beschrieben
   werden Wirkungen und Gegenmittel, keine Anleitung.

   Teilweise ausgesperrt (nur ``off``)
      Ändert er im laufenden System eine Datei bei gleicher Größe und
      Zeit, liegt die Änderung im Upper. Ohne Checkpoint ist sie nach dem
      Neustart weg, bei jeder Einstellung. Mit Checkpoint landet sie im
      Delta, aber der Fold übernimmt sie mit ``off`` nicht; nach dem
      Neustart steht im Root wieder der alte Inhalt. Das ist kein Schutz,
      den stst zusagt: Ändert er auch die Zeit, wird die Änderung wie jede
      andere übernommen. Bis zum Fold steht sie im Delta, und nach einem
      gescheiterten Fold ist sie über das gestapelte Delta sichtbar.
      Mit ``auto`` und ``on`` wird sie übernommen.
   Versteckt (alle Einstellungen)
      Eine Manipulation, die schon im Root-Dateisystem steht (geschrieben
      im Wartungsmodus, mit ``stst=off``, über ``/.stst-mnt/lower`` oder
      offline), findet der Fold nicht: Dateien, die in keinem Delta
      stecken, vergleicht er nur mit sich selbst. Enthält ein späteres,
      legitimes Delta dieselbe Datei, überschreiben ``auto`` und ``on`` die
      Manipulation; mit ``off`` bleibt sie bei gleicher Größe und Zeit
      bestehen.
   Spuren verwischt (nur ``off``)
      Viele Angriffe laufen über Umwege. Eine Manipulation bei gleicher
      Größe und Zeit, etwa an einem Programm, das Rechte verleiht, kann
      einem Angreifer im laufenden System die Rechte verschaffen, mit
      denen er seine eigentlichen Ziele erreicht. Diese weiteren
      Änderungen braucht er nicht zu verbergen; sie werden mit
      ``commit=shutdown`` regulär übernommen. Die Manipulation selbst
      nimmt mit ``off`` der nächste reguläre Boot zurück, weil der Fold
      sie nicht übernimmt. Danach steht im Root nur noch das Ergebnis, der
      Weg dorthin ist verschwunden, und der Angreifer kann sich hinter
      diesem Verhalten verstecken. Gegenmittel: ``auto`` oder ``on``; sie
      übernehmen die Manipulation ins Root und lassen sie damit
      nachweisbar bleiben, statt sie zu tilgen. Ohne Checkpoint
      verschwindet sie trotzdem, deshalb müssen Prüfungen der Integrität
      das laufende System erfassen, nicht nur das Root nach einem
      Neustart.

   stst härtet gegen Stromausfall, nicht gegen Angreifer mit
   root-Rechten: root kann die untere Schicht jederzeit beschreibbar
   remounten. Die Integrität des Roots zu prüfen, ist Aufgabe anderer
   Werkzeuge (Signaturen, dm-verity, IMA, AIDE o. ä.).

Absturz während des Checkpoints oder Folds:

+-------------------------------------+-------------------------------------+-------------------------------------------------+
| Absturz während                     | Zustand                             | Verhalten beim nächsten Boot                    |
+=====================================+=====================================+=================================================+
| Checkpoint, vor ``rename``          | ``.part`` unvollständig             | ``.part`` wird entfernt, auch wenn kein Delta   |
|                                     |                                     | wartet; Sitzung ohne Commit                     |
+-------------------------------------+-------------------------------------+-------------------------------------------------+
| Checkpoint, nach ``rename``         | Delta vollständig, untere Schicht   | Fold wie geplant                                |
|                                     | evtl. noch ``rw``                   |                                                 |
+-------------------------------------+-------------------------------------+-------------------------------------------------+
| Fold, während ``rsync``             | untere Schicht gemischt, Deltas     | neuer Durchgang über alle Deltas                |
|                                     | vorhanden, Reste in ``/.stst-tmp/`` |                                                 |
+-------------------------------------+-------------------------------------+-------------------------------------------------+
| Fold, beim Löschen der Deltas       | untere Schicht gefaltet, ein Teil   | neuer Durchgang über die übrigen Deltas; ändert |
|                                     | der Deltas noch vorhanden           | nichts mehr                                     |
+-------------------------------------+-------------------------------------+-------------------------------------------------+

Dateisystem-Prüfung der unteren Schicht
---------------------------------------

Mit aktivem stst prüft OpenRC das Root-Dateisystem nicht mehr: Sein Dienst
``fsck`` läuft erst nach dem Wechsel und sieht das Overlay. Der Fold
schreibt aber genau auf dieses Dateisystem. ``stst-init`` prüft es deshalb,
vor dem Fold und vor dem Stapelbau (``lib/stst/fsck.sh``). Geprüft wird nur
das Träger-Dateisystem von Root und Deltas; eigene Volumes mit Generationen
prüft OpenRC über die ``fstab``.

Leitlinie (Architektenentscheidung): die Arbeitsweise von OpenRC imitieren,
mit Plugins für Abweichungen einzelner Dateisysteme.

Befunde (Alpine 3.25, e2fsprogs, f2fs-tools 1.17; Quelltext 1.16):

* Auf dem read-only gemounteten Root arbeitet ``e2fsck -p`` normal und
  meldet nach einer Reparatur 3. ``fsck.f2fs -p`` verweigert die Arbeit
  (Exit-Code 8); ``-f`` prüft und repariert, meldet danach aber nur 1.
* In beiden Fällen sieht der Kernel nach der Reparatur noch den alten
  Stand. Das ist der Grund für den Neustart, den OpenRC bei 2 und 3
  auslöst (``reboot -f``, ohne Zähler).
* Ausgehängt arbeitet ``fsck.f2fs -p`` normal, und nach dem erneuten Mount
  ist der reparierte Stand sichtbar.
* ``-p`` verlässt sich bei beiden auf das Kennzeichen im Dateisystem. Einen
  unbemerkten Schaden findet nur ``-f``.

Exit-Codes und Reaktion:

+---------------------+-----------------------------+---------------------------------------------+
| Exit-Code           | Bedeutung                   | Reaktion                                    |
+=====================+=============================+=============================================+
| 0                   | sauber                      | weiter                                      |
+---------------------+-----------------------------+---------------------------------------------+
| 1                   | repariert                   | weiter                                      |
+---------------------+-----------------------------+---------------------------------------------+
| 2, 3                | repariert, Neustart nötig   | zweiter, erzwungener Lauf; sauber: Neustart,|
|                     |                             | sonst Fehlermodus                           |
+---------------------+-----------------------------+---------------------------------------------+
| 8                   | Prüfung nicht möglich       | Warnung, weiter                             |
+---------------------+-----------------------------+---------------------------------------------+
| alle anderen        | nicht repariert             | Fehlermodus                                 |
+---------------------+-----------------------------+---------------------------------------------+

Der zweite Lauf ersetzt den Neustart nicht. Er belegt, dass die Reparatur
gehalten hat, und verhindert ohne Zähler oder Kennzeichen eine
Neustartschleife; ein Ablageort auf einem defekten Dateisystem ist nicht
nötig. Er läuft mit ``-f``, weil der erste das Dateisystem als sauber
markiert hat.

Plugins (``lib/stst/fsck/<typ>.sh``, sonst ``default.sh``) liefern das
Kommando für ``auto`` und ``force``, übersetzen den Exit-Code in die übliche
Bedeutung und sagen, ob das Dateisystem gemountet (``mounted``) oder
ausgehängt (``detached``) geprüft wird. Alles andere ist Sache des Kerns,
auch das Aushängen, damit spätere Plugins es mitbenutzen können.

Prüfung im ausgehängten Zustand: ``stst-init`` kopiert Shell, ``mount``,
``umount``, ``pivot_root``, ``chroot`` und ``fsck.<typ>`` mit Bibliotheken auf
einen tmpfs (unter 3 MB), wechselt dorthin, hängt das Root-Dateisystem aus,
prüft, mountet es neu, kehrt zurück und startet sich selbst neu
(``fsck-detached.sh``). Die Bibliotheken nennt der dynamische Lader
(``--list``), denn ``ldd`` fehlt auf schlanken Systemen. Scheitert die
Vorbereitung, bleibt alles wie zuvor, und es gilt „Prüfung nicht möglich“.
Lässt sich das Dateisystem danach nicht mehr mounten, bleibt nur eine Shell
im RAM. Dieselbe Phase kann später dem Fernziel „Offline-Änderung“ dienen
(siehe `Betriebsarten`_).

``/forcefsck`` und ``forcefsck`` auf der Kernel-Kommandozeile gelten wie bei
OpenRC; ``fsck=off`` geht vor:

* Im laufenden System liegt die Datei im Upper. ``stst-checkpoint`` legt sie
  beim Shutdown direkt auf das Träger-Dateisystem, unabhängig von
  ``commit=``. In ein Delta gelangt sie nie, sonst brächte der Fold sie nach
  jeder Prüfung zurück.
* Auf dem Träger wird sie nur nach einer erfolgreichen Prüfung gelöscht. Nach
  einer Reparatur mit Neustart folgt also noch eine erzwungene Prüfung.
* Danach wird sie im Stapel weitergereicht: OpenRC prüft damit die übrigen
  Dateisysteme und löscht sie dort selbst.

Fehlermodus, wenn die Reparatur scheitert: Das System wird gebraucht, also
wird der Stapel gebaut, aber nichts schreibt auf das defekte Dateisystem.
Kein Fold (die Deltas werden gestapelt), kein Checkpoint, ``stst commit /``
wird abgelehnt. Das Ergebnis steht in ``/run/stst/<name>/fsck``.

Meldung an OpenRC: Der Dienst ``stst-fsck`` scheitert im Fehlermodus. Ohne
Root-Stapel startet er immer. Von selbst hängt nichts von ihm ab. ``rc-abort``
(der Weg von OpenRC) wurde verworfen, weil der Runlevel abbräche und das
Gerät nicht mehr erreichbar wäre. Wer das strenge Verhalten will, trägt
``rc_need="stst-fsck"`` in ``conf.d`` ein. Versuch mit OpenRC 0.64.3: Bei
``localmount`` oder ``fsck`` starten dann weder Netzwerk noch ``sshd``.

Die ``fstab`` wird bewusst nicht ausgewertet, auch nicht ihre Prüfnummer:
Sie beschreibt den Start ohne Root-Stapel. Dann prüft OpenRC selbst.

Getestet mit beschädigten Dateisystemen in der VM (``test/power/fsck.py``).

Verkettung zum ursprünglichen Init
----------------------------------

* ``stst.init=<pfad>`` bestimmt das Init, das nach dem Aufbau in der
  neuen Wurzel gestartet wird. ``originit=<pfad>`` wird als Alias
  akzeptiert.
* Ohne Angabe gilt die Suchreihenfolge des Kernels: ``/sbin/init``,
  ``/etc/init``, ``/bin/init``, ``/bin/sh``.
* Die eigenen Argumente von ``stst-init`` (z. B. ``single`` oder alles
  nach ``--`` auf der Kernel-Kommandozeile) werden unverändert
  weitergereicht.
* Fehlerpolitik ``stst.onerror=``. Im Vordergrund steht, dass das Gerät
  erreichbar bleibt („nach Hause humpeln“):

  ``init`` (Default)
     Ursprüngliches Init auf der unveränderten Wurzel, im ursprünglichen
     ``ro``/``rw``-Zustand; deutliche Meldung auf Konsole und in
     ``dmesg``.
  ``shell``
     Notfall-Shell.
  ``panic``
     ``stst-init`` beendet sich; der Kernel reagiert mit Panic bzw.
     Neustart gemäß ``panic=``.

* ``overlay=disable`` und ``/overlay/disable`` bleiben als Aliase für
  ``stst=off`` erhalten (Kompatibilität mit ``init-overlay``).

Wurzel-Varianten
----------------

``plain``-Store (erste Ausbaustufe)
   Die Root-Partition ist ein gewöhnliches RootFS,
   ``init=/sbin/stst-init`` liegt darin selbst. Kein Bootstrap nötig.

Store-Partition als Wurzel
   ``root=`` zeigt auf die Store-Partition. Auf deren Wurzel liegt ein
   kleines Bootstrap ``/.stst/`` mit statischer busybox, Bibliothek und
   ``init`` (``#!/.stst/busybox sh``); die Generationen liegen unter
   ``/gen/``. Damit funktionieren **alle** Store-Typen ohne
   Initramfs-Integration, auch Image-Roots: Die SquashFS- oder
   EROFS-Generation wird als Loop-Datei von der Store-Partition
   gemountet. Nach ``pivot_root`` bleibt die Store-Partition unter
   ``/.stst/store`` eingehängt, genau dort, wo Commit und Checkpoint sie
   brauchen.

Alpine im ``data``-Modus
   Die Wurzel ist ein tmpfs, ein Data-Volume ist gemountet. stst härtet
   dort Teilbäume als Service-Stapel, deren Store auf dem Data-Volume
   liegt. Ein Root-Stapel ist nicht vorgesehen.

Kernel-Module
-------------

``loop``, ``squashfs`` und ``overlay`` (später ``erofs``) müssen beim
Lauf der Werkzeuge verfügbar sein; dafür ist der Admin verantwortlich.
``stst-init`` prüft über ``/proc/filesystems`` bzw. ``/dev/loop-control``,
ob etwas fehlt, und versucht dann ``modprobe`` bzw. ``insmod``, wie
``insmodule`` in ``init-overlay``. Warum das gelingt, ist Sache des
Systems: Module fest im Kernel, im Initramfs, im Bootstrap ``/.stst/``
oder in einem ro-Mount vor ``stst-init``. Ein Abschnitt mit Hilfen dazu
folgt in der Benutzerdokumentation.

A/B-Partitionen (Alternative für den RPi)
   Zeiger ist ``root=`` in ``cmdline.txt``, Fallback über den
   ``tryboot``-Mechanismus der Firmware (zu verifizieren).

Initramfs-Hook-Modus
--------------------

Der Kern stellt den Aufbau als Funktion bereit:
``rootAssemble <alte-wurzel> <neue-wurzel>``. Sie kennt weder
``pivot_root`` noch ``switch_root``. Darauf setzen zwei Frontends auf:

Wrapper
   ``rootAssemble`` mit der aktuellen Wurzel, danach ``pivot_root`` und
   ``exec chroot`` zum ursprünglichen Init (siehe oben).

Initramfs-Hook
   Läuft im Initramfs, nachdem das Root gemountet ist und bevor das
   Initramfs ``switch_root`` ausführt: initramfs-tools ``init-bottom``
   (``${rootmnt}``), dracut ``pre-pivot`` (``$NEWROOT``), Alpine
   ``mkinitfs`` über eigenes ``init`` bzw. Patch (zu klären). Der Hook
   verschiebt das gemountete Root in einen Staging-Pfad, ruft
   ``rootAssemble`` auf und verschiebt das Ergebnis per ``mount --move``
   zurück an den Root-Pfad des Initramfs. Das Initramfs fährt danach
   unverändert fort und startet das Init aus seinem ``init=``;
   ``stst.init`` ist in diesem Modus überflüssig.

Zurückgestellt: Der Wrapper genügt auch, wenn das Root nur über das
Initramfs erreichbar ist (am RPi mit Root auf LVM geprüft), solange das
Initramfs ``init=`` durchreicht. Es gibt keine Sonderwege für einzelne
Initramfs-Systeme; der Hook-Modus kommt nur, wenn ein Fall ihn wirklich
braucht. Die Bibliothek ist dafür
busybox-ash-kompatibel und wird ins Initramfs übernommen.


Implementierung
===============

Repository-Struktur
-------------------

::

   stacked-stages/
       doc/
           design.rst
           usage.rst             Benutzerhandbuch (englisch)
           rootfs.rst            Root-Stapel (englisch)
       lib/stst/
           defaults.sh           alle Defaults an einer Stelle
           core.sh               Transaktionen, Dispatcher, Meldungen, mountinfo
           stack.sh              Stapel aufbauen, abbauen, committen
           config.sh             fstab-, cmdline- und conf-Auswertung
           store/squashfs.sh
           store/erofs.sh
           store/writable.sh
           store/plain.sh
           upper/none.sh
           upper/tmpfs.sh
           upper/zram.sh
           upper/persist.sh
           ptr/symlink.sh
           ptr/file.sh
           busy/proc.sh          Suche nach Benutzern eines Stapels
           delta.sh              Deltas: Checkpoint (SquashFS), Fold per rsync
           root.sh               stst-init, Fold beim Boot, Checkpoint des Root-Stapels
           fsck.sh, fsck/        Prüfung des Root-Dateisystems vor dem Aufbau
       hooks/                    mitgelieferte Hooks, README.rst je Verzeichnis
       boot/
           initramfs-tools/      init-bottom-Hook
           dracut/               pre-pivot-Modul
           bootstrap/            Inhalt von /.stst/ für Store-Partitionen
       sbin/
           stst                Multicall: stst, mount.stst, umount.stst, stst-init
       openrc/
           stst.initd
           stst-shutdown.initd
           stst-checkpoint.initd
           stst-fsck.initd
           stst-validate.initd
       examples/
           conf.d/stst.kernel-src
       test/

Konventionen
------------

* Alle Texte für Benutzer und Administratoren (Meldungen, Hilfe,
  Beispiele) sowie alle Kommentare im Code sind englisch. Die
  Entwicklungsunterlagen (dieses Dokument) bleiben vorerst deutsch und
  werden mittelfristig umgestellt.
* POSIX-sh, lauffähig unter busybox ash und dash. Keine Arrays, kein
  ``source``, kein ``==``, kein ``${var//…}``, keine ``[[ ]]``.
* Funktionen in camelCase wie in den bestehenden Scripten. Plugin-
  Funktionen tragen Art und Plugin als Präfix, mit Unterstrich als
  Namensraum-Trenner: ``store_squashfs_genBuild``.
* Variablen der Konfiguration in Großbuchstaben mit Präfix ``STST_``;
  interne Variablen in camelCase. Funktionen verwenden ``local`` (nicht
  POSIX, aber von busybox ash und dash unterstützt); das vermeidet
  Überraschungen bei der Wartung. Daher prüft ``checkbashisms`` ohne
  ``-p`` (Debian-Policy erlaubt ``local``), und ``shellcheck`` ignoriert
  SC3043.
* Jeder Schritt, der Zustand im Store ändert, endet mit ``sync``.
* Zeiger und Namen werden ausschließlich per ``rename`` umgesetzt; nie
  ``ln -f`` oder ``unlink`` plus ``link``.
* ``mksquashfs`` immer mit ``-noappend``; alles Weitere ist
  konfigurierbar.

Teststrategie
-------------

* Unit-Ebene: Plugins gegen Loop-Images und tmpfs-Stores.
* Fehlerinjektion: Umgebungsvariable ``STST_FAULT=<schritt>`` bricht an
  benannten Stellen der Transaktion hart ab. Jede Zeile der
  Absturzanalyse wird so als Testfall abgebildet.
* Simulierter Stromausfall in QEMU (``test/power/``, auch in der CI, f2fs
  und ext4): Ein aufzeichnender NBD-Server liefert Abbilder für beliebige
  Zeitpunkte in Checkpoint und Fold. Nach dem letzten Flush geschriebene
  Blöcke gehen ganz, teilweise oder gar nicht verloren. ``echo b >
  /proc/sysrq-trigger`` oder das Beenden der VM wären zu milde: Alles
  Geschriebene bliebe erhalten.
* Reale Tests auf dem RPi mit Stromtrennung.


Ausbaustufen
============

Fundament
---------

* ``core.sh``, Dispatcher; zunächst Konfiguration aus ``fstab`` und
  ``/etc/conf.d/stst[.<name>]`` mit Herkunftsprüfung.
* Umbau auf zwei Verwaltungsarten (siehe `Zwei Verwaltungsarten`_): Optionsstring als
  einziges Definitionsformat, Listenwerte mit ``|``, Laufzeitdatensatz,
  conf.d nach OpenRC, Init-Script als Bedienwerkzeug bei Verwaltung durch OpenRC mit
  Zusatzkommandos, ``mount.stst`` und ``umount.stst``, Kommando ``info``.
* Store ``squashfs`` mit Generationen, Zeiger ``symlink``, Upper
  ``tmpfs`` und ``none``.
* CLI und Multiplex-Service ``stst.<name>``.
* Signaldateien, ``gc``, ``validate=build``.
* Erster Anwender: ``squash_kernel`` als ``/etc/conf.d/stst.kernel-src``.
* Fehlerinjektion und Absturztests für den Commit.

Root (RPi, Alpine)
------------------

Folgt auf das Fundament, nutzt dieselbe Bibliothek.

* ``stst-shutdown``.
* tmpfs unter ``/run`` anlegen, falls er fehlt.
* Store ``plain`` (ersetzt ``mnt.system.rw`` und das Verhalten von
  ``init-overlay``).
* ``stst-init`` als Stufe nach dem Root-Mount mit Modi ``stacked`` und
  ``maint``, Verkettung zum ursprünglichen Init (``stst.init``,
  ``originit``) und Fehlerpolitik. Läuft mit und ohne Initramfs.
* Root zunächst ohne Commit: flüchtig, Wartung per ``stst.mode=maint``.

Nacharbeiten aus den Tests am RPi:

* ``stst-shutdown`` wurde im Boot-Runlevel zu früh gestoppt. Er läuft
  jetzt im Shutdown-Runlevel (erledigt), siehe `Dienste im
  Shutdown-Runlevel`_.
* ``stst-shutdown`` gibt immer eine Zeile aus (erledigt).
* Ausgaben im Shutdown-Runlevel waren auf der Konsole unsichtbar
  (erledigt), siehe `Konsole`_.
* Der Fold fand ein ``rsync`` nicht, das nur in einem Delta lag
  (erledigt); Anleitung „maintenance twice“ in ``doc/rootfs.rst``.
* Benutzerdokumentation (erledigt): Bei aktivem Root-Stapel gehen
  Konfigurationsänderungen beim Neustart verloren; ``fstab``.
* ``stst info`` bei Stores ohne Generationen (``plain``): statt leerer
  Zeiger- und Generationszeilen ``generation  plain (in place)``
  (erledigt).
* Kosmetik: Beim Mount über ``localmount`` (``mount -a``) zerreißen die
  schrittweisen Meldungen von ``mount.stst`` die Zeile „Mounting local
  filesystems ...“ von OpenRC. Kompaktere Ausgabe, wenn der Helper aus
  einem OpenRC-Dienst heraus läuft (``RC_SVCNAME`` gesetzt), oder
  Ausgabe über ``eindent``; später.
* Prüfung der unteren Schicht (zurückgestellt), siehe
  `Dateisystem-Prüfung der unteren Schicht`_.

Root-Commit
-----------

Umgesetzt:

* Checkpoint beim Shutdown (``stst-checkpoint``), Deltas als SquashFS.
  Option ``delta.format`` mit bisher nur dem Wert ``squashfs``.
* Fold in ``stst-init`` vor dem Overlay, auch bei ``stst.mode=maint``:
  OverlayFS-Sicht und ``rsync``, alle Deltas in einem Durchgang.
* Stapeln der Deltas nach einem gescheiterten Fold.
* Schutz von ``/.stst-mnt`` vor ``localmount`` durch ``need localmount``
  in ``stst-checkpoint``; ``no_umounts`` ist nicht mehr nötig.
* Tests: Fold gegen die Sicht von OverlayFS, auch nach einem teilweisen
  Fold (``t-delta``),
  Zyklen aus Checkpoint und Fold über mehrere Boots einer Fake-Wurzel
  mit Absturz und gescheitertem Fold (``t-root``).

Generationen für beschreibbare Stores
-------------------------------------

* Store ``writable`` mit ``reflink``, ``hardlink``, ``copy``.
* Wartung über ``pending`` und ``seal``.
* Root-Commit beim Shutdown (``stst-shutdown``), Bootstrap
  ``/.stst/``, Probestart-Zähler, ``stst-validate``.

Mehrstufige Stapel
------------------

* ``stages=``, Zwischenschicht ``delta``, Session-Delta, Checkpoint beim
  Shutdown, Fold in die Generation.
* Root mit Store-Partition als Wurzel und Bootstrap ``/.stst/``,
  auch für Image-Roots ohne Initramfs.

Integration
-----------

* ``uhelper``.
* Upper ``persist`` und ``zram``, Store ``erofs``.
* Initramfs-Hook-Modus (initramfs-tools, dracut, Alpine).
* Fold zwischen Delta-Schichten (Stapel mit mehr als drei Stufen).

Online-Betrieb
--------------

* Eingefrorener Upper, Rotation ohne Unterbrechung.
* Experimentelle Variante ``checkpoint.method=writethrough``.
* Auslöser ``idle`` (AutoFS-Expire) und Füllstand.
* Delta-Layer mit periodischer Kompaktierung, dm-verity, Zeiger
  ``ubootenv``.


Migration
=========

Vorhandene SquashFS-Images der bisherigen Scripte lassen sich ohne neues
Packen als Generation 1 übernehmen. Beispiel ``squash_kernel`` mit
``SQFS_DIRNAME=/var/cache/sqfs``; der neue Store liegt am Default-Ort
``/var/lib/stst/kernel-src`` (``%stst/kernel-src``):

#. Alten Service stoppen; dabei wird ein letztes Mal committet::

      rc-service squash_kernel stop
      rc-update del squash_kernel boot

#. Store anlegen und das Image übernehmen. ``kernel-src.sqfs`` ist ein
   Hardlink auf ``kernel-src.current.sqfs``; übernommen wird der Inhalt,
   der zuletzt gemountet war::

      mkdir -p /var/lib/stst/kernel-src/gen
      mv /var/cache/sqfs/kernel-src.sqfs /var/lib/stst/kernel-src/gen/00001.sqfs
      cd /var/lib/stst/kernel-src
      ln -s gen/00001.sqfs current
      ln -s gen/00001.sqfs valid
      sync

#. Prüfen und Reste entfernen::

      unsquashfs -s gen/00001.sqfs
      rm -f /var/cache/sqfs/kernel-src.current.sqfs /var/cache/sqfs/kernel-src.old.sqfs
      rmdir /var/cache/sqfs 2>/dev/null   # falls leer

#. Konfiguration nach dem Muster ``examples/conf.d/stst.kernel-src``,
   Service einrichten und starten::

      ln -s stst /etc/init.d/stst.kernel-src
      rc-update add stst.kernel-src boot
      rc-service stst.kernel-src start
      stst info kernel-src

   Wer den alten Ort behalten will, setzt ``STST_SOURCE`` auf einen
   absoluten Pfad (z. B. ``/var/cache/sqfs/kernel-src``) oder
   ``STST_STOREDIR=/var/cache/sqfs``.

Ohne vorhandenes Image erzeugt ``stst init <stapel>`` die erste
Generation aus dem Baum am Mountpoint. Anders als ``squash_kernel`` leert
``init`` den Baum darunter per Default nicht; der gemountete Stapel
verdeckt ihn, und der Administrator kann ihn als „Generation 0“ behalten
oder verschieben. ``stst init <stapel> --clear`` leert ihn nach
erfolgreichem Commit; das wird verweigert, solange unterhalb des Baums
andere Dateisysteme gemountet sind.


Offene Punkte und zu verifizierende Annahmen
============================================

Belegung: was bleibt
--------------------

* **Die alte Generation ist nach dem Commit belegt.** Betritt jemand den
  Mountpunkt während des Baus, gelingt der Commit, aber das Aushängen der
  alten Generation scheitert. Der Stapel wird dann nicht wieder eingehängt:
  Sichtbar bleibt die alte Generation, nur lesbar. Die Vorprüfung kann das
  nicht abfangen, sie läuft vor dem Bau.
* **Andere Mount-Namespaces.** Ein Prozess mit eigener Kopie des Mounts
  (``unshare -m``, Container) hält den Stapel nicht belegt und kann während
  des Baus schreiben; die Datei landete im Versuch in der Generation.
* **Übersieht die Suche einen Benutzer**, gilt die alte Folge: Änderungen aus
  ``preCommit`` bleiben im Stapel, schon ausgehängte Untermounts bleiben
  ausgehängt. Sie ließen sich aus einer Kopie (``mount --rbind``) zurückholen;
  zurückgestellt, um den Kern schlank zu halten.

Kern oder Hook
--------------

Grundsatz: Das Tooling bleibt so schlank, dass die Community es leicht
reviewen kann; Sonderfälle gehören in Plugins und Hooks. Zu prüfen ist, welche
vorhandenen Eigenschaften besser in Hooks leben. Kandidaten, ohne Vorentscheidung:

* ``fold.checksum=on`` und die Markierung ``.checksum``: überträgt nicht mehr
  als ``auto``, liest nur alles einmal.
* Das Weiterreichen von ``/forcefsck`` beim Checkpoint. Es läuft unabhängig
  von einem Commit; ``preCheckpoint`` läuft nur vor einem Checkpoint.
* ``signal.owner``, ``progress``, ``validate=`` und die Generationen mit
  ``keep=``: Optionen, die nur wenige brauchen.

Nicht geeignet sind Schritte, die scheitern dürfen müssen: Hooks brechen
nichts ab.

Anwender-Doku
-------------

Knapp, prägnant, mit Beispielen; alle Betriebsarten gleichwertig. Es fehlen:

* Reihenfolge der Einrichtung: Das Dateisystem des Stores muss gemountet
  sein, *bevor* ``stst init`` läuft. Sonst verdeckt der spätere Mount den
  Store, und der Stapel findet ihn nicht (Fund aus dem Feldtest). stst prüft
  das bewusst nicht.
* Beispiel ``/var/log`` als eigener Stapel. Unter Alpine liegt ``syslog`` im
  Runlevel ``boot``, braucht aber ``localmount``; ein Stapel aus der ``fstab``
  ist also schon gemountet. Busybox ``syslogd`` folgt auch einem später
  gemounteten Stapel. Weder Hook noch anderer Runlevel ist nötig. Für ``stst
  commit`` im Betrieb muss ``syslog`` angehalten werden.
* ``/var/log`` und ``/var/cache`` vom Root trennen, damit sie dessen Upper
  nicht füllen. Vorher ``/var/cache/rc`` im Root-Dateisystem löschen: OpenRC
  liest den Cache, bevor ``localmount`` läuft, und fände dort immer den alten.
* Voller Upper des Root-Stapels: Dateien werden abgeschnitten, der Commit macht
  es dauerhaft. Den Cache von OpenRC rettet ``50-openrc-deptree``; von Hand
  hilft ``rc-update -u``.
* Größe des Uppers: ``size=…%`` zählt nur den RAM. Swap vergrößert den Upper
  nicht, nimmt aber ausgelagerte Seiten auf; auf einer SD-Karte schreibt er
  damit auf den Flash.
* Upgrades: Kernel, Initramfs und Bootloader in ``maint``, weil ``/boot``
  außerhalb des Stapels liegt (Verweis auf
  https://wiki.alpinelinux.org/wiki/Upgrading_Alpine). Andere Pakete gehen auch
  in ``stacked``; den Kernel mit ``apk upgrade --ignore <paket>`` auslassen.
* ``fold.checksum=on`` liest bei jedem Fold alle Daten. Das kann schwache
  Stellen eines Datenträgers früh zeigen und ihm Gelegenheit zum Auffrischen
  geben; vorsichtig formulieren, denn ob er das tut, ist seine Sache, und
  SD-Karten haben meist kein SMART. Gilt nicht für ``fsck``.

Feldtest
--------

Bestanden am 20.12.2026 auf dem RPi Zero 2 (Alpine, Root auf LVM mit f2fs):
Hooks, ``commit.fs``, Commit über die Hilfsstelle, Inhaltsvergleich im Fold,
Signaldateien, voller Upper. Die Tests stehen als Rundgang in ``demo_de.rst``.

Noch offen, vom Architekten vorerst verschoben:

* Stromausfälle mit diesem Stand, auch während ``stst commit`` eines Stapels.
  Der Stand davor hat sie auf dem RPi bestanden, der jetzige bisher nur in der
  CI (virtuelle Maschine, nur Root-Stapel).
* Falsche Uhr: ``swclock`` nach einem Stromausfall mit alter Zeit, Verhalten
  von ``rsync`` und ``chronyd`` (``makestep``).
* Root-Stapel unter Gentoo.
* Betrieb über ein VPN.

Geplant
-------

* ``--dry-run`` für Subkommandos, bei denen es sinnvoll ist, z. B. ``stst
  init``: prüft die Optionen und zeigt, was geschähe, ohne etwas zu tun;
  mit ``-v`` bzw. ``--verbose`` ausführlicher. Zeitlich nahe ``uhelper``.
  Voraussetzung ist die vollständige Prüfung der Optionswerte: Heute werden
  falsche Werte bei ``mode``, ``commit``, ``keep``, ``store``,
  ``squashfs.comp`` und ``upper.opts`` angenommen und fallen erst später oder
  gar nicht auf.
* Wiki-Artikel für Alpine, nur in einem Branch, erst nach einigen Wochen oder
  Monaten Bewährung.
* Meldung an OpenRC: ``savecache`` schreibt den Cache nicht atomar; bei
  vollem Dateisystem bleibt ein abgeschnittener ``deptree`` zurück, der beim
  Boot ungeprüft benutzt wird.
* Alpine-Paket: ``README.rst`` der Hooks evtl. in ein ``-doc``-Paket.
* Dieses Dokument auf Englisch umstellen.
* Kosmetik: Beim Aushängen nach einem Commit heißt die alte Generation in der
  Meldung ``00001.sqfs (deleted)``, weil ``gc`` ihr Image schon entfernt hat.

Einzelfragen
------------

* Wie verhält sich ``overlaytmpfs`` des Alpine-Initramfs zu
  ``stst-init``? (``init=`` reicht das Initramfs durch, am RPi geprüft.)
* Root-Commit beim Shutdown: Reihenfolge ``killprocs``, ``savecache``
  und ``mount-ro`` im OpenRC-Shutdown-Runlevel auf Alpine und Gentoo.
* Geklärt (mksquashfs 4.6.1, Kernel 6.18): ``mksquashfs`` übernimmt
  Whiteouts, ``trusted.overlay.opaque`` und ``security.capability``
  unverändert, OverlayFS wertet Whiteouts und Opaque-Kennzeichen aus
  einer SquashFS-Schicht korrekt aus. Weitere ``trusted.overlay.*``
  (``origin``, ``impure``, ``uuid``) stören als untere Schicht nicht und
  gelangen beim Fold nicht in die untere Schicht: OverlayFS verbirgt sie
  in der Sicht, aus der ``rsync`` liest.
* Geklärt am RPi: ``localmount`` hängt beim Herunterfahren
  ``/.stst-mnt/lower`` und ``/.stst-mnt/rw`` ohne ``EBUSY`` aus, also ohne
  ``fuser -k``. Für den Checkpoint müssen sie gemountet bleiben; dafür
  sorgt ``need localmount`` in ``stst-checkpoint`` (siehe `Dienste im
  Shutdown-Runlevel`_).
* busybox ``mount`` auf Alpine: Ruft sie ``mount.stst`` auf (hängt von
  der Build-Konfiguration ab), reicht sie den Optionsstring unverändert
  weiter, dekodiert sie ``\040``? (busybox 1.36 auf Ubuntu ruft den Helper
  auf und reicht den String unverändert weiter.)
* Legt das Alpine-Initramfs (``mkinitfs``) einen tmpfs unter ``/run`` an
  und nimmt ihn in die neue Wurzel mit? Übernimmt OpenRC einen beim
  Start bereits gemounteten ``/run`` unverändert (Alpine, Gentoo)?
* Service-Stapel mit ``noauto``-Zeile plus conf.d: wird erkundet (siehe
  `conf.d (verwaltet durch OpenRC)`_).
* Validierung: Plugin, Hintergrundlauf, manuelle Bestätigung, Prüfung
  über ``unsquashfs -s`` hinaus.
* ``hardlink``-Klone im direkten ``maint``-Modus: zulassen mit Warnung,
  oder dort immer ``copy`` bzw. Overlay mit persistentem Upper erzwingen?
* (Zurückgestellt) Root-Generationen auf dem RPi: Bootstrap-Verzeichnis auf einer
  Partition oder A/B-Partitionen mit ``tryboot``?
* Werden Kernel-Parameter mit Punkt (``stst.*``) wirklich nicht als
  Umgebungsvariablen an ``init`` übergeben? Unabhängig davon wird
  ``/proc/cmdline`` gelesen.
* Honorieren alle relevanten Initramfs-Systeme ``init=`` (genkernel:
  ``real_init=``)? Wo nicht, bleibt nur der Hook-Modus.
* Entschieden: Der Upper wird für den Root-Checkpoint mit ``mksquashfs``
  gesichert, gefaltet wird mit ``rsync`` aus einer OverlayFS-Sicht.
  ``rsync`` ist Pflicht, ``cp -a`` wird nicht verwendet.
* ``preAssemble`` am Root-Stapel, z. B. um ein Dateisystem nach dem
  Vergrößern des LVM-Volumes anzupassen. Ein einfacher Hook genügt nicht:
  Es liefe vor ``init``, und ``resize.f2fs`` braucht ein ausgehängtes
  Dateisystem (ext4 wächst auch gemountet). Naheliegend ist ein Plugin pro
  Dateisystem in derselben RAM-Umgebung wie ``stst-fsck``.
* Sinnvolle Defaults für ``checkpoint`` und ``fold.max`` auf
  Flash-Medien (Schreiblast pro Checkpoint).
