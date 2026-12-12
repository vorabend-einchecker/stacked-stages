======================================
stst (Stacked Stages) – Designdokument
======================================

:Status: Entwurf
:Datum: 2026-12-11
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
   ``sealed``: Änderungen sind flüchtig, bis ein Commit erfolgt.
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
   das ein Commit.


Architektur
===========

Schichten
---------

::

   Deklaration      fstab  |  Kernel-Kommandozeile  |  /etc/conf.d/stst[.<name>]
                        \            |                     /
   Frontends     mount.stst   stst-init   stst (CLI)   OpenRC-Service
                        \            |              |          /
   Kern                Zustandsautomat, Stapel, Transaktionen (core.sh)
                        /            |              \
   Plugins          store/*       upper/*          ptr/*        Hooks
                  squashfs        none             symlink      preMount
                  erofs           tmpfs            file         postMount
                  writable        zram             ubootenv     preCommit
                  plain           persist                       postCommit
                                  delta (Zwischenschicht)       preCheckpoint

* Die **Deklaration** beschreibt, *was* ein Stapel ist.
* Die **Frontends** sind dünne Einstiegspunkte. Alle sind dasselbe
  Multicall-Script und verhalten sich nach ``argv[0]``.
* Der **Kern** kennt nur Fähigkeiten und Plugin-Funktionen, keine
  Dateisystemnamen.
* **Plugins** implementieren je einen Vertrag. **Hooks** sind optionale
  Shell-Funktionen pro Stapel (z. B. ``emerge --sync`` vor dem Commit,
  Bind-Mount für ``distfiles``).

Modi
----

``sealed``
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
Kernel-Kommandozeile.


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
| Store      | Fähigkeit  | Generation                 | Modus ``sealed``                | Modus ``maint``                       |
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
   Flüchtig im RAM. Größe über ``upper.size``.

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
   ``mv -T`` (``rename``).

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

#. Konsistenz herstellen (siehe `Konsistenz beim Commit`_).
#. Hook ``preCommit``.
#. Neue Generationsnummer ``N`` bestimmen.
#. ``genBuild`` nach ``gen/N.part`` aus der gemergten Sicht.
   Bei ``writable``: zuerst ``genClone current N.part``, dann ``rsync
   -aHAX --numeric-ids --delete -x`` aus der gemergten Sicht.
#. ``genSeal N``: ``sync``, Prüfung (``unsquashfs -s``, Test-Mount),
   ``rename`` auf ``gen/N``, ``sync``.
#. ``previous`` auf das bisherige ``current`` setzen.
#. ``current`` auf ``N`` setzen.
#. Upper verwerfen. Bei ``persist`` genügt es, dass ``base`` nicht mehr zu
   ``current`` passt; das Leeren erfolgt sofort oder spätestens beim
   nächsten Start.
#. Validierung gemäß ``validate=``; beim Default ``build`` wird ``valid``
   sofort auf ``N`` gesetzt.
#. Hook ``postCommit``; ``gc`` gemäß ``gc=`` (Default ``auto``: nach
   jedem Commit und jeder Validierung).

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
| nach ``rename``, vor Zeigern      | ``gen/N`` ohne Zeiger               | ``current`` alt; ``N`` verwaist, ``status`` meldet  |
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
Start im Modus ``sealed`` läuft die alte Generation; ``pending`` bleibt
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

Prüfen und verweigern
   Wie bisher: ``fuser -m``; ist der Baum belegt, wird der Commit
   verweigert und protokolliert.

Shutdown nach ``killprocs``
   Im OpenRC-Shutdown-Runlevel läuft der Commit nach ``killprocs`` und vor
   ``mount-ro`` (Reihenfolge zu verifizieren). Danach gibt es keine
   Schreiber mehr. Für den Root-Stapel ist das der Regelfall.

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
   /store/usr-src     /usr/src         stst  name=kernel-src,store=squashfs,upper=tmpfs,commit=shutdown           0 0
   /store/var-lib     /var/lib         stst  name=var-lib,store=writable,upper=tmpfs,commit=manual,keep=3       0 0
   /dev/mmcblk0p3     /opt/data        stst  name=data,store=plain,upper=none,mode=sealed                       0 0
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
| ``upper.size`` | Größe                                      | tmpfs-Default  | Größe des flüchtigen Uppers                  |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``mode``       | ``sealed``, ``maint``                      | ``sealed``     | Betriebsmodus                                |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``commit``     | ``none``, ``manual``, ``shutdown``,        | ``manual``     | Auslöser für Commits                         |
|                | ``idle``                                   |                |                                              |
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
| ``clone``      | ``auto``, ``reflink``, ``hardlink``,       | ``auto``       | Klonverfahren für ``writable``               |
|                | ``copy``                                   |                |                                              |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``ptr``        | ``symlink``, ``file``, ``ubootenv``        | ``symlink``    | Zeiger-Plugin                                |
+----------------+--------------------------------------------+----------------+----------------------------------------------+
| ``ovl.*``      | OverlayFS-Optionen                         | –              | Durchreichen an OverlayFS, z. B.             |
|                |                                            |                | ``ovl.xino=off``                             |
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

Kompressor-Defaults: Bei zwei Schichten immer ``xz``. Bei drei oder mehr
Schichten ``zstd`` für Zwischenschichten und ``xz`` für die unterste.

conf.d
------

Ein Stapel lässt sich vollständig in der ``fstab`` beschreiben (Pflicht
für den Root-Stapel) oder vollständig bzw. teilweise in ``/etc/conf.d``:

``/etc/conf.d/stst``
   Allgemeine Werte für alle Stapel.
``/etc/conf.d/stst.<name>``
   Werte für einen Stapel; gleichzeitig die conf.d-Datei des
   Multiplex-Services ``stst.<name>``.

Beide sind POSIX-sh-Fragmente. Ein Schlüssel ``foo.bar`` der ``fstab``
heißt dort ``STST_FOO_BAR``; Quelle und Mountpoint heißen
``STST_SOURCE`` und ``STST_TARGET``. Optionen, die Leerzeichen oder Kommas
brauchen (z. B. ``STST_SQUASHFS_OPTS``), stehen nur hier.

Regeln:

* ``STST_<KEY>`` in ``/etc/conf.d/stst`` ist eine **allgemeine Vorgabe**
  für alle Stapel.
* **Spezifische Quellen** eines Stapels sind: ``STST_<KEY>_<name>`` in
  ``/etc/conf.d/stst`` (OpenRC-Stil wie ``config_eth0``), ``STST_<KEY>``
  in ``/etc/conf.d/stst.<name>`` und die ``fstab``-Zeile. Im
  Variablennamen steht ``_`` für jedes Zeichen von ``<name>`` außer
  Buchstaben und Ziffern: ``STST_UPPER_kernel_src``.
* Eine spezifische Quelle überschreibt die allgemeine Vorgabe.
* Setzen zwei spezifische Quellen denselben Schlüssel, ist das ein
  Fehler, auch bei gleichem Wert. Die Meldung nennt Schlüssel und beide
  Quellen.
* Ein Stapel existiert nur, wenn mindestens eine spezifische Quelle ihn
  nennt.
* Stapelnamen beginnen mit einem Kleinbuchstaben und bestehen aus
  ``a-z``, ``0-9``, ``.``, ``_``, ``-``. Damit ist ``STST_UPPER_SIZE``
  (Schlüssel) nie mit ``STST_UPPER_<name>`` zu verwechseln.
* Ohne ``name=`` leitet sich der Name aus dem Mountpoint ab: ``/usr/src``
  wird ``usr-src``, ``/`` wird ``root``.
* In der ``fstab`` werden ``ovl.*``-Optionen zu ``STST_OVL_OPTS``
  zusammengefasst; Mount-Optionen wie ``noauto``, ``nofail`` und ``x-*``
  werden ignoriert, unbekannte Optionen sind ein Fehler.
* Wofür Hook-Funktionen in conf.d dienen sollen, ist noch zu klären.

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

Signaldateien
-------------

``/run/stst/<name>/nocommit``
   Unterdrückt den nächsten automatischen Commit (flüchtig, wird dabei
   verbraucht).

``<store>/nocommit``
   Unterdrückt automatische Commits dauerhaft.

``<store>/commit-requested``
   Fordert beim nächsten Shutdown einen Commit an, auch bei
   ``commit=manual``. Wird nach erfolgreichem Commit entfernt.

``commit-requested`` hat Vorrang vor beiden ``nocommit``: Verlorene
Daten wiegen schwerer als eine ungewollte Generation. Ein flüchtiges
``nocommit`` wird dabei ebenfalls verbraucht.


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
ist (``fuser -m``), wenn kein Overlay gemountet ist oder wenn die
gemountete Generation nicht ``current`` ist. Nach dem Commit wird der
Stapel auf der neuen Generation neu aufgebaut; der flüchtige Upper ist
damit verworfen.

Außerhalb von ``openrc-run`` bindet das CLI die Funktionsbibliothek von
OpenRC ein, sofern vorhanden, sonst eine schlichte Ersatzausgabe.


Frontends
=========

``stst`` (CLI)
--------------

+------------------------------+------------------------------------------------------+-------------------------------+
| Kommando                     | Wirkung                                              | Bisher                        |
+==============================+======================================================+===============================+
| ``init <stapel>``            | erste Generation aus dem vorhandenen Baum erzeugen   | ``makeImage``                 |
+------------------------------+------------------------------------------------------+-------------------------------+
| ``mount <stapel>``           | Stapel gemäß Modus mounten                           | ``start``                     |
+------------------------------+------------------------------------------------------+-------------------------------+
| ``umount <stapel>``          | Stapel aushängen, ggf. mit Commit gemäß ``commit=``  | ``stop``                      |
+------------------------------+------------------------------------------------------+-------------------------------+
| ``commit <stapel>``          | Commit ausführen                                     | ``squash``                    |
+------------------------------+------------------------------------------------------+-------------------------------+
| ``checkpoint <stapel>``      | Upper als Session-Delta sichern                      | –                             |
+------------------------------+------------------------------------------------------+-------------------------------+
| ``discard <stapel>``         | Upper bzw. ``pending`` verwerfen                     | ``revert``                    |
+------------------------------+------------------------------------------------------+-------------------------------+
| ``status [<stapel>]``        | Modus, Generationen, Zeiger, ungesicherte Änderungen | ``hasChanges``, ``show``      |
+------------------------------+------------------------------------------------------+-------------------------------+
| ``maint <stapel>``           | in den Wartungsmodus wechseln (Teilbäume)            | ``mnt.system.rw start``       |
+------------------------------+------------------------------------------------------+-------------------------------+
| ``seal <stapel>``            | Wartung abschließen                                  | ``mnt.system.rw stop``        |
+------------------------------+------------------------------------------------------+-------------------------------+
| ``validate <stapel>``        | ``valid`` auf ``current`` setzen                     | –                             |
+------------------------------+------------------------------------------------------+-------------------------------+
| ``dump <stapel> [<gen>]``    | Generationen auflisten bzw. read-only einhängen      | –                             |
+------------------------------+------------------------------------------------------+-------------------------------+
| ``gc <stapel>``              | Generationen und ``.part``-Reste aufräumen           | –                             |
+------------------------------+------------------------------------------------------+-------------------------------+

``mount.stst`` und ``umount.stst``
----------------------------------

Helper für ``mount(8)``. Die Quelle des Overlays wird als
``stst:<name>@<gen>`` gesetzt; damit ist jeder Mount in
``/proc/self/mountinfo`` selbstbeschreibend, ohne zusätzliche Zustandsdatei.
Mit util-linux kann ``uhelper=stst`` dafür sorgen, dass ``umount``
den Helper aufruft. Das ist Komfort, nicht Basis: busybox unterstützt es
nicht. Ohne Helper-Unterstützung werden die Zeilen mit ``noauto``
versehen und vom OpenRC-Service gemountet.

OpenRC-Services
---------------

``stst``
   Boot-Runlevel, ``need localmount``. Mountet ``stst``-Zeilen der
   ``fstab`` in Reihenfolge, beim Stop Commit gemäß ``commit=`` in
   umgekehrter Reihenfolge.

``stst-shutdown``
   Shutdown-Runlevel, nach ``killprocs``, vor ``mount-ro``. Commit für
   Stapel, die beim Stop von ``stst`` belegt waren, insbesondere ``/``.

``stst-validate``
   Default-Runlevel, spät. Setzt ``valid`` für alle Stapel.

``stst-init``
   ``init=``-Wrapper für den Root-Stapel (siehe unten).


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

#. ``/proc`` mounten, falls nötig, und ``/proc/cmdline`` auswerten.
   Parameter mit Punkt (``stst.*``) reicht der Kernel nicht als
   Umgebung an ``init`` weiter (zu verifizieren); ``stst-init`` liest
   daher grundsätzlich ``/proc/cmdline``.
#. Läuft ``stst-init`` nicht als PID 1: Abbruch.
#. Bei ``stst=off`` oder ``stst.mode=maint`` mit ``plain``-Store:
   sofort das ursprüngliche Init starten (siehe unten).
#. Generation bereitstellen; beim ``plain``-Store die Wurzel per Bind,
   anschließend ``remount,bind,ro`` (in ``init-overlay`` fehlte das,
   ``robase`` war beschreibbar sichtbar).
#. Zwischenschichten und Upper bereitstellen, Overlay mit Quelle
   ``stst:root@<gen>`` mounten.
#. Vorhandene Mounts (``/dev``, ``/proc`` …) verschieben; Store,
   Generation, Zwischenschichten und Upper unter ``/.stst/`` der neuen
   Wurzel erreichbar machen.
#. ``pivot_root . .stst/pivot`` und ``exec chroot . <init> <argumente>``.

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
* Fehlerpolitik ``stst.onerror=``:

  ``ro`` (Default)
     Ursprüngliches Init auf der unveränderten Wurzel, read-only.
  ``init``
     Ursprüngliches Init auf der unveränderten Wurzel, wie gemountet.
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
   brauchen. Benötigte Module (``loop``, ``squashfs``, ``overlay``) sind
   eingebaut oder werden per ``insmod`` aus ``/.stst/modules/<kver>/``
   geladen, wie ``insmodule`` in ``init-overlay``.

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

Der Hook-Modus ist nötig, wenn das Root selbst nur über das Initramfs
erreichbar ist (Verschlüsselung, LVM, Netzwerk), oder wenn man die
Integration ins Initramfs bevorzugt. Die Bibliothek ist dafür
busybox-ash-kompatibel und wird ins Initramfs übernommen.


Implementierung
===============

Repository-Struktur
-------------------

::

   stacked-stages/
       doc/
           design.rst
       lib/stst/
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
           delta.sh              Zwischenschichten: Checkpoint, Fold
       boot/
           initramfs-tools/      init-bottom-Hook
           dracut/               pre-pivot-Modul
           bootstrap/            Inhalt von /.stst/ für Store-Partitionen
       sbin/
           stst                Multicall: stst, mount.stst, umount.stst, stst-init
       openrc/
           stst.initd
           stst-shutdown.initd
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
* Simulierter Stromausfall in QEMU: ``echo b > /proc/sysrq-trigger``
  startet sofort neu, ohne ``sync``.
* Reale Tests auf dem RPi mit Stromtrennung.


Ausbaustufen
============

Fundament
---------

* ``core.sh``, Dispatcher, Konfiguration aus ``fstab`` und
  ``/etc/conf.d/stst[.<name>]``.
* Store ``squashfs`` mit Generationen, Zeiger ``symlink``, Upper
  ``tmpfs`` und ``none``.
* CLI und Multiplex-Service ``stst.<name>``.
* Signaldateien, ``gc``, ``validate=build``.
* Erster Anwender: ``squash_kernel`` als ``/etc/conf.d/stst.kernel-src``.
* Fehlerinjektion und Absturztests für den Commit.

Root (RPi, Alpine)
------------------

Wird parallel zum Fundament begonnen, nutzt dieselbe Bibliothek.

* Store ``plain`` (ersetzt ``mnt.system.rw`` und das Verhalten von
  ``init-overlay``).
* ``stst-init`` als Stufe nach dem Root-Mount mit Modi ``sealed`` und
  ``maint``, Verkettung zum ursprünglichen Init (``stst.init``,
  ``originit``) und Fehlerpolitik. Läuft mit und ohne Initramfs.
* Root zunächst ohne Commit: flüchtig, Wartung per ``stst.mode=maint``.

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

* ``mount.stst``, ``uhelper``, Sammel-Service für ``fstab``-Zeilen.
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
``SQFS_DIRNAME=/var/cache/sqfs``:

#. Alten Service stoppen; dabei wird ein letztes Mal committet::

      rc-service squash_kernel stop
      rc-update del squash_kernel boot

#. Store anlegen und das Image übernehmen. ``kernel-src.sqfs`` ist ein
   Hardlink auf ``kernel-src.current.sqfs``; übernommen wird der Inhalt,
   der zuletzt gemountet war::

      mkdir -p /var/cache/sqfs/kernel-src/gen
      mv /var/cache/sqfs/kernel-src.sqfs /var/cache/sqfs/kernel-src/gen/00001.sqfs
      cd /var/cache/sqfs/kernel-src
      ln -s gen/00001.sqfs current
      ln -s gen/00001.sqfs valid
      sync

#. Prüfen und Reste entfernen::

      unsquashfs -s gen/00001.sqfs
      rm -f /var/cache/sqfs/kernel-src.current.sqfs /var/cache/sqfs/kernel-src.old.sqfs

#. Konfiguration nach dem Muster ``examples/conf.d/stst.kernel-src``,
   Service einrichten und starten::

      ln -s stst /etc/init.d/stst.kernel-src
      rc-update add stst.kernel-src boot
      rc-service stst.kernel-src start
      stst status kernel-src

Ohne vorhandenes Image erzeugt ``stst init <stapel>`` die erste
Generation aus dem Baum am Mountpoint. Anders als ``squash_kernel`` leert
``init`` den Baum darunter per Default nicht; der gemountete Stapel
verdeckt ihn, und der Administrator kann ihn als „Generation 0“ behalten
oder verschieben. ``stst init <stapel> --clear`` leert ihn nach
erfolgreichem Commit; das wird verweigert, solange unterhalb des Baums
andere Dateisysteme gemountet sind.


Offene Punkte und zu verifizierende Annahmen
============================================

* Ruft busybox ``mount`` Helper der Form ``mount.<typ>`` auf? Davon hängt
  ab, ob ``noauto`` plus Service der Regelfall wird.
* Reicht das Alpine-Initramfs ``init=`` an das gemountete Root weiter?
  Wie verhält sich ``overlaytmpfs`` dazu?
* Reihenfolge ``killprocs`` und ``mount-ro`` im OpenRC-Shutdown-Runlevel
  auf Alpine und Gentoo.
* ``mv -T`` und ``sync <datei>`` in der eingesetzten busybox-Version.
* Ruft ``mount -o remount,ro`` (z. B. aus OpenRCs ``mount-ro``) einen
  Helper ``mount.stst`` auf? Vermutlich nicht, da der Kernel den Typ
  ``overlay`` meldet. Davon hängt ab, ob ein verweigerter Commit dort
  nachgeholt werden kann oder nur in ``stst-shutdown``.
* Belegter Teilbaum beim Stop mit ``commit=shutdown``: Fundament
  verweigert und protokolliert.
* Validierung: Plugin, Hintergrundlauf, manuelle Bestätigung, Prüfung
  über ``unsquashfs -s`` hinaus.
* Zweck von Hook-Funktionen in conf.d.
* ``hardlink``-Klone im direkten ``maint``-Modus: zulassen mit Warnung,
  oder dort immer ``copy`` bzw. Overlay mit persistentem Upper erzwingen?
* Root-Generationen auf dem RPi: Bootstrap-Verzeichnis auf einer
  Partition oder A/B-Partitionen mit ``tryboot``?
* Werden Kernel-Parameter mit Punkt (``stst.*``) wirklich nicht als
  Umgebungsvariablen an ``init`` übergeben? Unabhängig davon wird
  ``/proc/cmdline`` gelesen.
* Honorieren alle relevanten Initramfs-Systeme ``init=`` (genkernel:
  ``real_init=``)? Wo nicht, bleibt nur der Hook-Modus.
* Modulladen ohne Initramfs bei Image-Roots: Kernel-Version im
  Bootstrap mitführen oder ``loop``, ``squashfs``, ``overlay`` fest
  einbauen?
* ``trusted``-xattrs und Whiteouts beim Kopieren des Uppers: mit busybox
  ``cp -a`` ausreichend, oder ist rsync Pflicht?
* Sinnvolle Defaults für ``checkpoint`` und ``fold.max`` auf
  Flash-Medien (Schreiblast pro Checkpoint).
