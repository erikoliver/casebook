# SPDX-FileCopyrightText: (C) 2026 Erik Oliver
# SPDX-License-Identifier: Apache-2.0

TOOLS := import review solutions validate hint-audit
BINS := $(addprefix bin/casebook-,$(TOOLS))
CORE := Casebook/Model.swift Casebook/Progress.swift Casebook/Rules.swift
STORAGE := Casebook/CaseStorage.swift Casebook/LibraryPackage.swift Tools/DocumentOptions.swift
SCAN := $(CORE) Casebook/Scan.swift Casebook/MapImage.swift Casebook/Outlines.swift Casebook/Features.swift Casebook/Classes.swift
REVIEW := Tools/Review.swift
MAC_BUILD := /tmp/casebook-mac-$(shell id -u)

.PHONY: all app tools
all: app

# Xcode's Mac build phase calls "make tools". Keep that target independent.
app: | bin
	xcodebuild -quiet -project Casebook.xcodeproj -scheme Casebook -configuration Release \
		-destination 'platform=macOS' -derivedDataPath "$(MAC_BUILD)" build
	rsync -a --delete "$(MAC_BUILD)/Build/Products/Release/Casebook.app/" bin/Casebook.app/

tools: $(BINS)

bin/casebook-import: $(STORAGE) $(SCAN) Casebook/ClueReview.swift Tools/ImportPuzzle.swift
bin/casebook-review: $(STORAGE) $(SCAN) $(REVIEW) Tools/BuildReview.swift
bin/casebook-solutions: $(STORAGE) $(CORE) Casebook/Race.swift Casebook/Solution.swift $(REVIEW) Tools/Solutions.swift
bin/casebook-validate: $(STORAGE) $(CORE) Tools/ValidateSave.swift
bin/casebook-hint-audit: $(STORAGE) $(CORE) Casebook/Hint.swift Casebook/PuzzleSolver.swift Casebook/Race.swift Casebook/Solution.swift $(REVIEW) Tools/HintAudit.swift

$(BINS): Makefile | bin
	xcrun --sdk macosx swiftc -O -module-cache-path /tmp/casebook-cache $(foreach f,$(filter %.swift,$^),"$(CURDIR)/$(f)") -o $@

bin:
	mkdir -p bin
