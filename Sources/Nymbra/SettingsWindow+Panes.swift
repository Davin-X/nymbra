import AppKit
import CoreText
import Foundation
import NymbraCore
import NymbraInput

// The settings window's panes: one builder per tab of the window.
extension SettingsWindowController {
    // MARK: - Panes

    /// The live preview, kept outside the scroll view so it stays in sight while
    /// a prompt or palette is picked further down.
    func previewHeader() -> NSView {
        let pane = paneStack()
        pane.edgeInsets.bottom = 4

        let previewCard = cardView()
        let previewStack = NSStackView()
        previewStack.orientation = .vertical
        previewStack.translatesAutoresizingMaskIntoConstraints = false
        previewCard.addSubview(previewStack)
        NSLayoutConstraint.activate([
            previewStack.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor),
            previewStack.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor),
            previewStack.topAnchor.constraint(equalTo: previewCard.topAnchor),
            previewStack.bottomAnchor.constraint(equalTo: previewCard.bottomAnchor),
        ])

        // Preview topline with traffic lights
        let topline = NSView()
        topline.translatesAutoresizingMaskIntoConstraints = false
        topline.heightAnchor.constraint(equalToConstant: 36).isActive = true
        topline.wantsLayer = true
        topline.layer?.borderWidth = 1
        topline.layer?.borderColor = NSColor(red: 0.153, green: 0.169, blue: 0.224, alpha: 1.0).cgColor  // #272b39
        for i in 0..<3 {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3
            dot.layer?.backgroundColor = NSColor(red: 0.255, green: 0.275, blue: 0.329, alpha: 1.0).cgColor  // #414654
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.widthAnchor.constraint(equalToConstant: 6).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 6).isActive = true
            topline.addSubview(dot)
            NSLayoutConstraint.activate([
                dot.leadingAnchor.constraint(equalTo: topline.leadingAnchor, constant: 10 + CGFloat(i) * 10),
                dot.centerYAnchor.constraint(equalTo: topline.centerYAnchor),
            ])
        }
        let previewLabel = NSTextField(labelWithString: "~/src/nymbra — shell preview")
        previewLabel.font = .systemFont(ofSize: 14)
        previewLabel.textColor = NSColor(red: 0.537, green: 0.569, blue: 0.639, alpha: 1.0)  // #8991a3
        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        topline.addSubview(previewLabel)
        NSLayoutConstraint.activate([
            previewLabel.leadingAnchor.constraint(equalTo: topline.leadingAnchor, constant: 46),
            previewLabel.centerYAnchor.constraint(equalTo: topline.centerYAnchor),
        ])
        previewStack.addArrangedSubview(topline)

        // Preview content - use the existing PreviewView but embedded
        preview.translatesAutoresizingMaskIntoConstraints = false
        previewStack.addArrangedSubview(preview)
        // Pinned above the settings, so a large font must not push them off the window:
        // past this height the preview shows its top lines only.
        preview.heightAnchor.constraint(lessThanOrEqualToConstant: 220).isActive = true
        preview.wantsLayer = true
        preview.layer?.masksToBounds = true

        pane.addArrangedSubview(previewCard)
        previewCard.widthAnchor.constraint(equalTo: pane.widthAnchor, constant: -40).isActive = true
        return pane
    }

    func appearancePane() -> NSView {
        let pane = paneStack()

        fontPopup.target = self
        fontPopup.action = #selector(fontChanged(_:))
        fontPopup.widthAnchor.constraint(equalToConstant: 280).isActive = true

        fontSizeField.target = self
        fontSizeField.action = #selector(fontSizeTyped(_:))
        fontSizeField.alignment = .right
        fontSizeField.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        fontSizeField.widthAnchor.constraint(equalToConstant: 64).isActive = true
        fontSizeField.setAccessibilityLabel("Font size")
        fontSizeStepper.target = self
        fontSizeStepper.action = #selector(fontSizeStepped(_:))
        fontSizeStepper.minValue = Configuration.Appearance.fontSizeRange.lowerBound
        fontSizeStepper.maxValue = Configuration.Appearance.fontSizeRange.upperBound
        fontSizeStepper.increment = 1
        fontSizeStepper.setAccessibilityLabel("Font size")
        let sizeControls = NSStackView(views: [fontSizeField, fontSizeStepper])
        sizeControls.spacing = 6

        pane.addArrangedSubview(formGrid([("Font", fontPopup), ("Size", sizeControls)]))

        pane.addArrangedSubview(heading("Prompt style"))
        let promptGrid = promptStyleGrid()
        pane.addArrangedSubview(promptGrid)
        promptGrid.widthAnchor.constraint(equalTo: pane.widthAnchor, constant: -40).isActive = true

        pane.addArrangedSubview(heading("Theme"))
        let themeGrid = themeGalleryGrid()
        pane.addArrangedSubview(themeGrid)
        themeGrid.widthAnchor.constraint(equalTo: pane.widthAnchor, constant: -40).isActive = true

        pane.addArrangedSubview(NSButton(title: "Customize Colours…", target: self,
                                         action: #selector(selectAdvancedPage(_:))))
        return pane
    }

    func advancedPane() -> NSView {
        let pane = paneStack()

        pane.addArrangedSubview(heading("Colour overrides"))
        pane.addArrangedSubview(note("Optional fine-tuning for the selected theme."))

        galleryModifiedNote.textColor = .secondaryLabelColor
        galleryModifiedNote.isHidden = true
        galleryRevertButton.target = self
        galleryRevertButton.action = #selector(revertColours(_:))
        galleryRevertButton.isHidden = true
        let modifiedRow = NSStackView(views: [galleryModifiedNote, galleryRevertButton])
        modifiedRow.spacing = 8
        pane.addArrangedSubview(modifiedRow)

        let paletteGrid = NSGridView(numberOfColumns: 4, rows: 0)
        paletteGrid.rowSpacing = 10
        paletteGrid.columnSpacing = 24
        // Otherwise it can stretch one column and split the swatches apart.
        paletteGrid.setContentHuggingPriority(.required, for: .horizontal)

        let names = Palette.interfaceNames + Palette.ansiNames
        for start in stride(from: 0, to: names.count, by: 4) {
            var cells: [NSView] = []
            for name in names[start..<min(start + 4, names.count)] {
                let well = NSColorWell()
                well.identifier = NSUserInterfaceItemIdentifier(name)
                well.target = self
                well.action = #selector(colourChanged(_:))
                well.setAccessibilityLabel(name)
                well.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    well.widthAnchor.constraint(equalToConstant: 64),
                    well.heightAnchor.constraint(equalToConstant: 26)
                ])
                colourWells[name] = well

                let cell = NSStackView(views: [well, caption(name)])
                cell.orientation = .vertical
                cell.alignment = .leading
                cell.spacing = 3
                cells.append(cell)
            }
            paletteGrid.addRow(with: cells)
        }
        pane.addArrangedSubview(paletteGrid)

        contrastLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        pane.addArrangedSubview(contrastLabel)

        let divider = separator()
        pane.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: pane.widthAnchor, constant: -40).isActive = true
        pane.addArrangedSubview(formGrid([
            ("Settings file", NSButton(title: "Show in Finder", target: self,
                                       action: #selector(revealSettingsFile(_:)))),
            ("", note("Hand-editable JSON, stored locally on this Mac.")),
            ("Defaults", NSButton(title: "Reset All…", target: self, action: #selector(resetAll(_:)))),
            ("", note("Resets appearance, behaviour, shortcuts and shell.")),
        ]))
        return pane
    }

    /// A visual preset picker whose swatches use Nymbra's actual palette data.
    func themeGalleryGrid() -> NSView {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .width
        container.spacing = 10

        gallery.removeAll()
        var rows: [[NSView]] = []
        var cells: [NSView] = []
        for preset in Configuration.Colours.Preset.allCases {
            let card = ThemeCardView(preset: preset, target: self, action: #selector(themeCardClicked(_:)))
            gallery.append(card)
            cells.append(card)
            if cells.count == 4 {
                rows.append(cells)
                cells.removeAll()
            }
        }
        if !cells.isEmpty { rows.append(cells) }
        let grid = equalWidthGrid(rows: rows, columns: 4, spacing: 8)
        container.addArrangedSubview(grid)
        grid.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        return container
    }

    func promptStyleGrid() -> NSView {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 8
        container.translatesAutoresizingMaskIntoConstraints = false

        promptApplyToggle.target = self
        promptApplyToggle.action = #selector(promptStyleApplyToggled(_:))
        promptApplyToggle.state = configuration.appearance.promptStyleApplied ? .on : .off
        promptApplyToggle.toolTip = "zsh tabs use the selected prompt. Open tabs redraw it, or take it "
            + "at their next prompt."
        container.addArrangedSubview(promptApplyToggle)

        var rows: [[NSView]] = []
        var cells: [NSView] = []
        promptStyleCards.removeAll()
        for style in PromptStyle.allCases {
            let id = style.rawValue
            let card = HoverCardButton()
            card.title = ""
            card.setAccessibilityLabel("\(style.title) prompt style")
            card.bezelStyle = .regularSquare
            card.isBordered = false
            card.wantsLayer = true
            card.layer?.cornerRadius = 10
            card.layer?.borderWidth = 1
            card.layer?.backgroundColor = NSColor(red: 0.114, green: 0.129, blue: 0.173, alpha: 1.0).cgColor
            card.setButtonType(.momentaryChange)
            card.translatesAutoresizingMaskIntoConstraints = false
            card.heightAnchor.constraint(equalToConstant: 100).isActive = true

            let cardStack = NSStackView()
            cardStack.orientation = .vertical
            cardStack.alignment = .leading
            cardStack.spacing = 4
            cardStack.edgeInsets = NSEdgeInsets(top: 11, left: 12, bottom: 11, right: 12)
            cardStack.translatesAutoresizingMaskIntoConstraints = false

            let nameLabel = NSTextField(labelWithString: style.title)
            nameLabel.font = .systemFont(ofSize: 14, weight: .medium)
            nameLabel.textColor = NSColor(red: 0.886, green: 0.898, blue: 0.929, alpha: 1.0)  // #e2e5ed
            let descLabel = NSTextField(labelWithString: style.summary)
            descLabel.font = .systemFont(ofSize: 14)
            descLabel.textColor = NSColor(red: 0.682, green: 0.706, blue: 0.761, alpha: 1.0)  // #aeb4c2
            descLabel.maximumNumberOfLines = 2
            descLabel.lineBreakMode = .byWordWrapping
            let sampleLabel = NSTextField(labelWithString: "")
            sampleLabel.attributedStringValue = promptSample(style)
            sampleLabel.lineBreakMode = .byTruncatingTail
            sampleLabel.maximumNumberOfLines = 2
            sampleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            descLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            cardStack.addArrangedSubview(nameLabel)
            cardStack.addArrangedSubview(descLabel)
            cardStack.addArrangedSubview(sampleLabel)
            card.addSubview(cardStack)
            NSLayoutConstraint.activate([
                cardStack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                cardStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                cardStack.topAnchor.constraint(equalTo: card.topAnchor),
                cardStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            ])

            card.identifier = NSUserInterfaceItemIdentifier(id)
            card.target = self
            card.action = #selector(promptStyleSelected(_:))
            card.hoverChanged = { [weak self, weak card] in
                guard let self, let card else { return }
                self.stylePromptCard(card,
                                     selected: card.identifier?.rawValue == self.configuration.appearance.promptStyle)
            }
            promptStyleCards[id] = card
            stylePromptCard(card, selected: configuration.appearance.promptStyle == id)

            cells.append(card)
            if cells.count == 3 {
                rows.append(cells)
                cells.removeAll()
            }
        }
        if !cells.isEmpty { rows.append(cells) }

        let grid = equalWidthGrid(rows: rows, columns: 3, spacing: 10)
        container.addArrangedSubview(grid)
        grid.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true

        container.addArrangedSubview(note("zsh tabs wear the selected prompt, open ones included. "
                                          + "Branch names come from git."))

        return container
    }

    /// The text a gallery card shows for a style, drawn from the same model the
    /// preview draws from: a card that disagreed with the preview would be a
    /// preview of nothing. The runs keep their palette ink (and their filled
    /// block, where a Powerline-shaped prompt has one), so the card shows the
    /// style rather than a greyed-out description of it.
    func promptSample(_ style: PromptStyle) -> NSAttributedString {
        let regular = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let bold = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
        let sample = NSMutableAttributedString()
        for (lineIndex, runs) in PreviewView.promptLines(style, palette: previewPalette).enumerated() {
            if lineIndex > 0 {
                sample.append(NSAttributedString(string: "\n", attributes: [.font: regular]))
            }
            for run in runs {
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: run.bold ? bold : regular,
                    .foregroundColor: Self.nsColor(run.ink),
                ]
                if let paper = run.paper {
                    attributes[.backgroundColor] = Self.nsColor(paper)
                }
                sample.append(NSAttributedString(string: run.text, attributes: attributes))
            }
        }
        return sample
    }

    /// The palette the preview and the gallery cards draw with.
    var previewPalette: Palette {
        Palette(preset: configuration.colours.preset, overrides: configuration.colours.overrides)
    }

    /// Paint a prompt-style card as chosen or not. The selected card carries the
    /// accent border the concept shows, so the current choice is never a guess.
    func stylePromptCard(_ card: NSButton, selected: Bool) {
        let hovered = (card as? HoverCardButton)?.isHovered ?? false
        // The tile stays dark: its sample is drawn in the palette's ink.
        card.layer?.borderColor = (selected ? NSColor.controlAccentColor
                                   : hovered ? .systemGray
                                   : NSColor(red: 0.204, green: 0.224, blue: 0.286, alpha: 1.0)).cgColor
        card.layer?.borderWidth = selected ? 2 : 1
        card.setAccessibilitySelected(selected)
    }

    func behaviourPane() -> NSView {
        let pane = paneStack()

        cursorSegments.target = self
        cursorSegments.action = #selector(cursorShapeChanged(_:))
        for index in 0..<cursorSegments.segmentCount {
            cursorSegments.setWidth(74, forSegment: index)
        }
        blinkToggle.target = self
        blinkToggle.action = #selector(blinkChanged(_:))
        scrollbackField.target = self
        scrollbackField.action = #selector(scrollbackTyped(_:))
        scrollbackField.alignment = .right
        scrollbackField.widthAnchor.constraint(equalToConstant: 100).isActive = true
        confirmToggle.target = self
        confirmToggle.action = #selector(confirmChanged(_:))
        shellIntegrationToggle.target = self
        shellIntegrationToggle.action = #selector(shellIntegrationChanged(_:))
        updateCheckToggle.target = self
        updateCheckToggle.action = #selector(updateCheckChanged(_:))

        pane.addArrangedSubview(formGrid([
            ("Cursor shape", cursorSegments),
            ("", blinkToggle),
            ("", note("Programs can change the cursor for a while. It blinks in the focused pane only.")),
            ("Scrollback lines", scrollbackField),
            ("", confirmToggle),
            ("", note("Warns when a command is still running.")),
            ("", shellIntegrationToggle),
            ("", note("Command History and notifications. New tabs only (zsh).")),
            ("", updateCheckToggle),
            ("", note("Asks GitHub once every 24 hours. Nothing is downloaded or installed.")),
        ]))
        return pane
    }

    func keyboardPane() -> NSView {
        let pane = paneStack()

        pane.addArrangedSubview(note("Click a shortcut and press a new combination. "
                                     + "Other keys continue to your shell."))

        shortcutFilter.placeholderString = "Filter commands"
        shortcutFilter.sendsSearchStringImmediately = true
        shortcutFilter.delegate = self
        pane.addArrangedSubview(shortcutFilter)
        shortcutFilter.widthAnchor.constraint(equalTo: pane.widthAnchor, constant: -40).isActive = true

        shortcutFilterEmpty.textColor = .secondaryLabelColor
        shortcutFilterEmpty.isHidden = true
        pane.addArrangedSubview(shortcutFilterEmpty)

        keyboardRows.removeAll()

        let listStack = NSStackView()
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 0

        for (command, shortcut) in Command.bindings() {
            let field = ShortcutCaptureButton(title: shortcut?.display ?? "Record", target: self,
                                               action: #selector(shortcutRecordRequested(_:)))
            field.identifier = NSUserInterfaceItemIdentifier(command.rawValue)
            field.setAccessibilityLabel("\(command.title) shortcut")
            field.setAccessibilityHelp("Click, then press a modifier and key combination to record a shortcut.")
            field.widthAnchor.constraint(equalToConstant: 120).isActive = true
            shortcutFields[command] = field

            let restore = NSButton(title: "Default", target: self, action: #selector(shortcutRestoreDefault(_:)))
            restore.identifier = NSUserInterfaceItemIdentifier(command.rawValue)
            restore.setAccessibilityLabel("Restore default shortcut for \(command.title)")

            let controls = NSStackView(views: [field, restore])
            controls.spacing = 6
            controls.translatesAutoresizingMaskIntoConstraints = false

            let rowView = NSView()
            rowView.translatesAutoresizingMaskIntoConstraints = false

            let infoStack = NSStackView(views: [NSTextField(labelWithString: command.title),
                                                caption(command.explanation)])
            infoStack.orientation = .vertical
            infoStack.alignment = .leading
            infoStack.spacing = 2
            infoStack.translatesAutoresizingMaskIntoConstraints = false

            rowView.addSubview(infoStack)
            rowView.addSubview(controls)

            NSLayoutConstraint.activate([
                infoStack.leadingAnchor.constraint(equalTo: rowView.leadingAnchor),
                infoStack.centerYAnchor.constraint(equalTo: rowView.centerYAnchor),
                infoStack.widthAnchor.constraint(equalTo: rowView.widthAnchor, multiplier: 0.65),

                controls.trailingAnchor.constraint(equalTo: rowView.trailingAnchor),
                controls.centerYAnchor.constraint(equalTo: rowView.centerYAnchor),

                rowView.heightAnchor.constraint(equalToConstant: 43),
            ])

            // Inside the row, so filtering hides the line with it.
            if !listStack.arrangedSubviews.isEmpty {
                let line = separator()
                rowView.addSubview(line)
                NSLayoutConstraint.activate([
                    line.topAnchor.constraint(equalTo: rowView.topAnchor),
                    line.leadingAnchor.constraint(equalTo: rowView.leadingAnchor),
                    line.trailingAnchor.constraint(equalTo: rowView.trailingAnchor),
                ])
            }

            listStack.addArrangedSubview(rowView)
            rowView.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
            keyboardRows[command] = rowView
        }

        pane.addArrangedSubview(listStack)
        listStack.widthAnchor.constraint(equalTo: pane.widthAnchor, constant: -40).isActive = true

        shortcutWarning.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        pane.addArrangedSubview(shortcutWarning)
        return pane
    }

    func shellPane() -> NSView {
        let pane = paneStack()

        shellPopup.target = self
        shellPopup.action = #selector(shellChanged(_:))
        shellPopup.widthAnchor.constraint(equalToConstant: 280).isActive = true

        shellPathField.placeholderString = "/opt/homebrew/bin/fish"
        shellPathField.widthAnchor.constraint(equalToConstant: 224).isActive = true
        shellPathField.setAccessibilityLabel("Custom shell path")
        let use = NSButton(title: "Use", target: self, action: #selector(useCustomShell(_:)))
        let pathStack = NSStackView(views: [shellPathField, use])
        pathStack.spacing = 7

        // Carries the result of "Use", so a rejected path says why.
        shellNote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        shellNote.lineBreakMode = .byWordWrapping
        shellNote.maximumNumberOfLines = 0
        shellNote.preferredMaxLayoutWidth = 360

        pane.addArrangedSubview(formGrid([
            ("Shell", shellPopup),
            ("Custom path", pathStack),
            ("", shellNote),
        ]))
        return pane
    }
}
