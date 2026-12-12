import AppKit
import SwiftUI

/// Very small reminder card: Mr Bean, the message in a white box, and a drag handle.
struct ReminderCardView: View {
    let reminder: Reminder
    let duration: Double
    /// Yes: show a Done button and no progress bar. The card stays until a click.
    var needsConfirmation: Bool = false
    let onClose: () -> Void
    var onDragStart: () -> Void = {}
    var onDragChange: (CGSize) -> Void = { _ in }
    var onDragEnd: () -> Void = {}

    @State private var progress: CGFloat = 1
    @State private var appeared = false
    @State private var isDragging = false

    private let teal = Color(red: 0.13, green: 0.55, blue: 0.52)

    var body: some View {
        HStack(spacing: 4) {
            mascot
                .frame(width: 34, height: 34)

            HStack(alignment: .center, spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 3) {
                        Text(reminder.emoji)
                            .font(.system(size: 11))
                        Text(reminder.title)
                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                            .foregroundStyle(Color(red: 0.13, green: 0.18, blue: 0.21))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 2)
                        // A card that waits for Done has no small close button:
                        // Done sits at the right corner and does the same thing.
                        if !needsConfirmation {
                            Button(action: onClose) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 6, weight: .bold))
                                    .foregroundStyle(Color(red: 0.45, green: 0.47, blue: 0.50))
                                    .frame(width: 11, height: 11)
                                    .background(Circle().fill(Color(red: 0.93, green: 0.92, blue: 0.90)))
                            }
                            .buttonStyle(.plain)
                            .help("Close")
                        }
                    }

                    Text(reminder.detail)
                        .font(.system(size: 12))
                        .foregroundStyle(Color(red: 0.34, green: 0.38, blue: 0.42))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .truncationMode(.tail)

                    Spacer(minLength: 1)

                    if needsConfirmation {
                        Text("Click Done when finished")
                            .font(.system(size: 8))
                            .foregroundStyle(Color(red: 0.52, green: 0.50, blue: 0.46))
                    } else {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color(red: 0.90, green: 0.89, blue: 0.86))
                                Capsule().fill(teal).frame(width: max(0, geo.size.width * progress))
                            }
                        }
                        .frame(height: 2)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                if needsConfirmation {
                    Button(action: onClose) {
                        Text("Done")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(teal))
                    }
                    .buttonStyle(.plain)
                    .help("Done")
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color.black.opacity(0.07), lineWidth: 0.5)
            )

            dragHandle
        }
        .padding(5)
        .frame(width: 306, height: 46)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.996, green: 0.984, blue: 0.960),
                                 Color(red: 0.965, green: 0.941, blue: 0.898)],
                        startPoint: .top, endPoint: .bottom
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.black.opacity(0.07), lineWidth: 0.5)
        )
        .scaleEffect(appeared ? 1 : 0.96)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { appeared = true }
            if !needsConfirmation {
                withAnimation(.linear(duration: duration)) { progress = 0 }
            }
        }
    }

    /// Grab this icon and drag to move the card. The place is saved.
    private var dragHandle: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(Color(red: 0.52, green: 0.50, blue: 0.46))
            .frame(width: 12, height: 26)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.black.opacity(isDragging ? 0.10 : 0.05))
            )
            .contentShape(Rectangle())
            .help("Drag to move")
            .onHover { inside in
                if inside {
                    NSCursor.openHand.push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if !isDragging {
                            isDragging = true
                            onDragStart()
                        }
                        onDragChange(value.translation)
                    }
                    .onEnded { _ in
                        isDragging = false
                        onDragEnd()
                    }
            )
    }

    @ViewBuilder
    private var mascot: some View {
        if let image = Assets.mascot {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.black.opacity(0.07), lineWidth: 0.5)
                )
        } else {
            Text("🙂")
                .font(.system(size: 16))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 0.96, green: 0.94, blue: 0.88))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}
