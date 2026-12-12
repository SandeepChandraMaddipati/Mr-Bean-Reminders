import AppKit
import SwiftUI

/// Shows the reminder card above all app windows.
/// Drag the small handle on the card to move it. The place is saved and used again.
@MainActor
final class PanelController {
    static let cardSize = NSSize(width: 306, height: 46)

    private let panel: NSPanel
    private var hideWork: DispatchWorkItem?
    private let defaults = UserDefaults.standard

    private struct QueuedCard {
        let reminder: Reminder
        let duration: TimeInterval
        let sticky: Bool
    }

    /// Cards wait here, so two reminders that fall together both show up.
    private var queue: [QueuedCard] = []
    private var showingCard = false
    /// The card on screen now waits for a Done click.
    private var currentSticky = false
    /// Guards the hide step, so it runs once even if the fade does not report back.
    private var hideToken = 0
    /// Test hook: called for each card that goes on screen.
    var onPresent: ((String) -> Void)?

    private var dragStartOrigin: NSPoint?
    private var lastTranslation: CGSize = .zero

    private enum Key {
        static let originX = "mb.cardOriginX"
        static let originY = "mb.cardOriginY"
    }

    init() {
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: PanelController.cardSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovableByWindowBackground = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = false
        panel.becomesKeyOnlyIfNeeded = false
        // Keep the card out of screen shares, recordings and screenshots,
        // so other people on a call never see it.
        panel.sharingType = .none

        // One time: move the card back to the default place, now top center.
        if !defaults.bool(forKey: "mb.positionV2") {
            defaults.set(true, forKey: "mb.positionV2")
            defaults.removeObject(forKey: Key.originX)
            defaults.removeObject(forKey: Key.originY)
        }
    }

    // MARK: - Show

    /// Adds a card to the queue. Each card gets its own time on screen.
    func show(_ reminder: Reminder, duration: TimeInterval = 3.0, sticky: Bool = false) {
        queue.removeAll { $0.reminder.id == reminder.id }
        queue.append(QueuedCard(reminder: reminder, duration: duration, sticky: sticky))
        if queue.count > 4 { queue.removeFirst(queue.count - 4) }
        if !showingCard { presentNext() }
    }

    private func presentNext() {
        guard !queue.isEmpty else {
            showingCard = false
            return
        }
        let card = queue.removeFirst()
        showingCard = true
        present(card.reminder, duration: card.duration, sticky: card.sticky)
    }

    private func present(_ reminder: Reminder, duration: TimeInterval, sticky: Bool) {
        currentSticky = sticky
        let view = ReminderCardView(
            reminder: reminder,
            duration: duration,
            needsConfirmation: sticky,
            onClose: { [weak self] in self?.dismiss() },
            onDragStart: { [weak self] in self?.dragBegan() },
            onDragChange: { [weak self] translation in self?.dragMoved(translation) },
            onDragEnd: { [weak self] in self?.dragEnded() }
        )
        let host = NSHostingView(rootView: view)
        host.setFrameSize(PanelController.cardSize)

        panel.contentView = host
        placeCard()

        hideWork?.cancel()
        hideWork = nil
        // Stop a fade that is still finishing for the last card, or it would
        // hide this new card a moment after it came.
        hideToken += 1

        if panel.isVisible && panel.alphaValue > 0.9 {
            // Card is already up: swap the content without a fade, so it does not flicker.
            panel.orderFrontRegardless()
        } else {
            panel.alphaValue = 0
            // Order front even when another app is active.
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                panel.animator().alphaValue = 1
            }
        }

        if !sticky {
            scheduleHide(after: duration)
        }
        AppLog.write("card up: \(reminder.title)\(sticky ? " (waits for Done)" : "")")
        onPresent?(reminder.title)

        // If the card landed on another Space (a full screen call, for example),
        // put it in front again so the current screen shows it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.showingCard, self.panel.alphaValue > 0.5 else { return }
            guard !self.panel.isOnActiveSpace else { return }
            AppLog.write("card was on another space: \(reminder.title), showing it again")
            self.panel.orderFrontRegardless()
        }
    }

    /// Ends the current card and shows the next card in the queue, if any.
    func dismiss() {
        hideWork?.cancel()
        hideWork = nil
        hideCard()
    }

    private func hideCard() {
        currentSticky = false
        guard panel.isVisible else {
            showingCard = false
            presentNext()
            return
        }
        hideToken += 1
        let token = hideToken
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self else { return }
            Task { @MainActor in self.finishHide(token) }
        })
        // The fade may not report back on every Mac. Hide anyway, a little later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            self?.finishHide(token)
        }
    }

    private func finishHide(_ token: Int) {
        guard token == hideToken else { return }
        // A card that waits for Done must not close by itself.
        guard !currentSticky else { return }
        hideToken += 1
        panel.alphaValue = 0
        panel.orderOut(nil)
        showingCard = false
        presentNext()
    }

    func resetPosition() {
        defaults.removeObject(forKey: Key.originX)
        defaults.removeObject(forKey: Key.originY)
        if panel.isVisible { placeCard() }
    }

    var savedPositionText: String {
        guard let origin = savedOrigin() else { return "default top center" }
        return "\(Int(origin.x)), \(Int(origin.y))"
    }

    // MARK: - Dragging

    private func dragBegan() {
        dragStartOrigin = panel.frame.origin
        lastTranslation = .zero
        hideWork?.cancel()
        hideWork = nil
        NSCursor.closedHand.push()
    }

    private func dragMoved(_ translation: CGSize) {
        guard dragStartOrigin != nil else { return }
        let dx = translation.width - lastTranslation.width
        let dy = translation.height - lastTranslation.height
        lastTranslation = translation
        guard dx != 0 || dy != 0 else { return }
        panel.setFrameOrigin(NSPoint(x: panel.frame.origin.x + dx,
                                     y: panel.frame.origin.y - dy))
    }

    private func dragEnded() {
        NSCursor.pop()
        guard dragStartOrigin != nil else { return }
        dragStartOrigin = nil
        lastTranslation = .zero
        saveOrigin()
        if !currentSticky { scheduleHide(after: 1.2) }
    }

    // MARK: - Position

    private func scheduleHide(after seconds: TimeInterval = 3.0) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.currentSticky else { return }
            self.dismiss()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func saveOrigin() {
        defaults.set(panel.frame.origin.x, forKey: Key.originX)
        defaults.set(panel.frame.origin.y, forKey: Key.originY)
    }

    private func savedOrigin() -> NSPoint? {
        guard defaults.object(forKey: Key.originX) != nil,
              defaults.object(forKey: Key.originY) != nil else { return nil }
        return NSPoint(x: defaults.double(forKey: Key.originX),
                       y: defaults.double(forKey: Key.originY))
    }

    private func placeCard() {
        let size = PanelController.cardSize

        if let origin = savedOrigin(), isVisibleOnSomeScreen(origin: origin, size: size) {
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
            return
        }

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        panel.setFrame(
            NSRect(x: (visible.midX - size.width / 2).rounded(),
                   y: (visible.maxY - size.height - 16).rounded(),
                   width: size.width,
                   height: size.height),
            display: true
        )
    }

    private func isVisibleOnSomeScreen(origin: NSPoint, size: NSSize) -> Bool {
        let rect = NSRect(origin: origin, size: size)
        return NSScreen.screens.contains { screen in
            let overlap = screen.visibleFrame.intersection(rect)
            return overlap.width > 80 && overlap.height > 40
        }
    }

    // MARK: - Diagnostics

    var diagnostics: String {
        let frame = panel.frame
        return "panel visible=\(panel.isVisible) alpha=\(String(format: "%.2f", panel.alphaValue)) sticky=\(currentSticky) frame=\(Int(frame.origin.x)),\(Int(frame.origin.y)) \(Int(frame.width))x\(Int(frame.height)) level=\(panel.level.rawValue) saved=\(savedPositionText)"
    }

    /// Test helper: is a card on screen now.
    var isCardVisible: Bool { panel.isVisible && panel.alphaValue > 0.01 }

    /// Test helper: how other people see the card in a capture.
    var debugSharingType: NSWindow.SharingType { panel.sharingType }

    /// Test helper: the saved card place, as text.
    var debugSavedPosition: String { savedPositionText }

    /// Test helper: move the card the same way the drag handle does.
    func testDrag(by translation: CGSize) {
        dragBegan()
        dragMoved(translation)
        dragEnded()
    }

    func capture(to path: String) {
        guard let view = panel.contentView, view.bounds.width > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}
