# Stapelwart – Einstieg für Bauen, Testen, Installieren (GNU Make 3.81 aus den Command Line Tools)
LABEL   := local.stapelwart
APP     := $(HOME)/Applications/Stapelwart.app
BIN     := $(APP)/Contents/MacOS/stapelwart
LOG     := $(HOME)/.cache/stapelwart.log
DOMAIN   = gui/$$(id -u)

.PHONY: build test cert install restart stop log dump status icon clean help

build:            ## Release bauen
	swift build -c release --product stapelwart

test:             ## Selbsttest
	swift run selftest

cert:             ## einmalig: Codesigning-Zertifikat anlegen (Passwortdialog)
	scripts/make-cert.sh

install:          ## bauen, Bundle anlegen, signieren, LaunchAgent (neu) starten
	scripts/install.sh

restart:          ## laufenden Dienst neu starten
	launchctl kickstart -k $(DOMAIN)/$(LABEL)

stop:             ## Dienst stoppen
	launchctl bootout $(DOMAIN)/$(LABEL)

log:              ## Log mitlesen (folgt auch nach dem Rotieren)
	tail -F $(LOG)

dump:             ## Momentaufnahme: Bildschirme, Spaces, Fenster, Fokus
	$(BIN) --dump

status:           ## Sicht des Dienstes: Spalten, Plätze, freie Fenster, Mindestbreiten
	$(BIN) --status

icon:             ## App-Symbol und README-Logo aus docs/logo.py neu erzeugen
	scripts/make-icon.sh

clean:            ## Build-Verzeichnis löschen
	rm -rf .build

help:             ## diese Übersicht
	@grep -E '^[a-z]+:.*## ' Makefile | sed -e 's/:.*## /\t/'
