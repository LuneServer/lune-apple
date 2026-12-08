import AetherEngine
import SwiftUI
import UIKit
import LuneKit
import LuneUI

/// Renders `AetherEngine` subtitle cues (`.text`, styled ASS/SRT `.richText` with `\an`/`\pos`
/// placement, and PGS/DVB/DVD `.image` bitmaps) directly inside the active rendered video frame
/// so cues never stretch across letterbox bars or shift when HUD controls appear. Text cues use
/// the user's synced `SubtitleStyle`; source (ASS) colours that stay legible are kept.
struct AetherSubtitleOverlayView: View {
    let cues: [SubtitleCue]
    let sourceTime: Double
    let videoSize: CGSize?
    var style: SubtitleStyle = .default

    private var activeCues: [SubtitleCue] {
        cues.filter { sourceTime >= $0.startTime && sourceTime <= $0.endTime }
    }

    /// Active cues as drawn: bitmaps untouched, text cues grouped into boxes (see `SubtitleTextGrouper`).
    private var activeItems: [OverlayItem] {
        var items: [OverlayItem] = []
        var textCues: [SubtitleCue] = []
        for cue in activeCues {
            if case .image(let subImage) = cue.body {
                items.append(.bitmap(id: cue.id, image: subImage))
            } else {
                textCues.append(cue)
            }
        }
        items += SubtitleTextGrouper.group(textCues, allCues: cues).map { .text($0) }
        return items
    }

    var body: some View {
        GeometryReader { proxy in
            let videoRect = computeVideoRect(in: proxy.size)
            let active = activeItems
            let scale = Self.metricsScale(for: proxy.size)

            ZStack {
                ForEach(active) { item in
                    switch item {
                    case .bitmap(_, let subImage):
                        bitmapCueView(subImage, videoRect: videoRect)
                    case .text(let block):
                        positionedTextCue(
                            attributed: attributedText(block.runs, scale: scale),
                            placement: block.placement,
                            videoRect: videoRect,
                            scale: scale
                        )
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: - Bitmap Subtitles (PGS / DVB / DVD)

    private func bitmapCueView(_ subImage: SubtitleImage, videoRect: CGRect) -> some View {
        let targetRect = mapBitmapRect(subImage, onto: videoRect)
        return Image(uiImage: UIImage(cgImage: subImage.cgImage))
            .resizable()
            .interpolation(.high)
            .frame(width: max(1, targetRect.width), height: max(1, targetRect.height))
            .position(x: targetRect.midX, y: targetRect.midY)
    }

    private func mapBitmapRect(_ subImage: SubtitleImage, onto videoRect: CGRect) -> CGRect {
        let norm = subImage.position
        let canvas = subImage.canvasSize
        if canvas.width > 0, canvas.height > 0, videoRect.width > 0, videoRect.height > 0 {
            let canvasAspect = canvas.width / canvas.height
            let canvasHeightOnScreen = videoRect.width / canvasAspect
            let canvasOriginY = videoRect.midY - canvasHeightOnScreen / 2.0
            return CGRect(
                x: videoRect.minX + norm.minX * videoRect.width,
                y: canvasOriginY + norm.minY * canvasHeightOnScreen,
                width: norm.width * videoRect.width,
                height: norm.height * canvasHeightOnScreen
            )
        }
        return CGRect(
            x: videoRect.minX + norm.minX * videoRect.width,
            y: videoRect.minY + norm.minY * videoRect.height,
            width: norm.width * videoRect.width,
            height: norm.height * videoRect.height
        )
    }

    // MARK: - Text & Styled ASS Subtitles

    @ViewBuilder
    private func positionedTextCue(
        attributed: AttributedString,
        placement: SubtitleTextPlacement?,
        videoRect: CGRect,
        scale: CGFloat
    ) -> some View {
        let alignmentNum = placement?.alignment ?? 2 // ASS default: bottom-center
        let textAlignment = horizontalTextAlignment(for: alignmentNum)
        // A `\pos` cue is a typeset sign (an episode title, a shop front), meant to sit on the
        // picture over the text it translates, not in a caption box: draw it boxless with an
        // outline. Dialogue keeps the user's style; colour and size still apply to both.
        let style = placement?.position != nil ? signStyle : style
        // Cap the width without `.frame(maxWidth:)`: that frame grows to whatever width it is
        // offered, so every box measured ~1440 pt wide and `\an1`/`\an3` signs were drawn ~720 pt
        // away from their anchor (a right-aligned title card landed mid-screen).
        let label = SubtitleWidthCap(maxWidth: min(videoRect.width - 140 * scale, 1440 * scale)) {
            Text(attributed)
                .multilineTextAlignment(textAlignment)
                .lineSpacing(6 * scale)
                .subtitleGlyphEffects(style, shadowOpacity: 0.95)
                .padding(.horizontal, 22 * scale)
                .padding(.vertical, 8 * scale)
                .subtitleBox(style, opacity: 0.62)
        }

        if let pos = placement?.position {
            // `\pos` names the point the numpad alignment anchors to (e.g. \an9 = top-right corner),
            // so lay the box out from that anchor and then keep the whole box inside the picture.
            AnchoredSubtitleLayout(
                anchor: anchorUnitPoint(for: alignmentNum),
                point: CGPoint(
                    x: videoRect.minX + pos.x * videoRect.width,
                    y: videoRect.minY + pos.y * videoRect.height
                ),
                bounds: videoRect.insetBy(dx: min(40, videoRect.width * 0.03), dy: min(28, videoRect.height * 0.03))
            ) {
                label
            }
        } else {
            let boxAlignment = swiftUIAlignment(for: alignmentNum)
            let insetX: CGFloat = 70 * scale
            let insetY: CGFloat = 44 * scale
            Color.clear
                .frame(width: videoRect.width, height: videoRect.height)
                .overlay(alignment: boxAlignment) {
                    label
                        .padding(.horizontal, insetX)
                        .padding(.vertical, insetY)
                }
                .position(x: videoRect.midX, y: videoRect.midY)
        }
    }

    private var signStyle: SubtitleStyle {
        var sign = style
        sign.background = false
        sign.outline = true
        return sign
    }

    /// Point sizes and insets are authored for the 1920 × 1080 pt tvOS canvas (scale 1). On
    /// iPhone and iPad they scale with the stage height, with a floor so captions stay readable
    /// on a phone (and in portrait, where the picture is a letterboxed band).
    static func metricsScale(for stageSize: CGSize) -> CGFloat {
        #if os(tvOS)
        return 1
        #else
        guard stageSize.height > 0 else { return 1 }
        let shortSide = min(stageSize.width, stageSize.height)
        return min(1, max(0.42, shortSide / 1080 * 1.12))
        #endif
    }

    private func attributedText(_ runs: [SubtitleTextRun], scale: CGFloat) -> AttributedString {
        var result = AttributedString()
        for run in runs {
            var segment = AttributedString(run.text)
            let pointSize: CGFloat
            if let fs = run.fontSize, fs > 0 {
                // ASS play-res font sizes typically range ~20–72; map smoothly onto the 10-foot scale
                // (then `scale` brings it down to the phone / tablet stage).
                pointSize = min(max(CGFloat(fs) * 1.15, 26), 60) * style.fontScale * scale
            } else {
                pointSize = 40 * style.fontScale * scale
            }
            var font = Font.system(size: pointSize, weight: run.isBold ? .bold : .medium)
            if run.isItalic {
                font = font.italic()
            }
            segment.font = font
            // Cues sit on a dark translucent box (or, with it off, on video behind a drop shadow), so
            // only keep source colours that stay legible there: dark sign colours (typeset for a
            // light background) fall back to the user's subtitle colour.
            if let c = run.color, SubtitleTextGrouper.isLegibleOnDarkBox(c) {
                segment.foregroundColor = Color(
                    .sRGB,
                    red: Double(c.r) / 255.0,
                    green: Double(c.g) / 255.0,
                    blue: Double(c.b) / 255.0,
                    opacity: 1
                )
            } else {
                segment.foregroundColor = style.textColor
            }
            if run.isUnderlined {
                segment.underlineStyle = .single
            }
            if run.isStruckThrough {
                segment.strikethroughStyle = .single
            }
            result.append(segment)
        }
        return result
    }

    // MARK: - Geometry & Alignment Helpers

    private func computeVideoRect(in stageSize: CGSize) -> CGRect {
        guard stageSize.width > 0, stageSize.height > 0 else { return .zero }
        guard let videoSize, videoSize.width > 0, videoSize.height > 0 else {
            return CGRect(origin: .zero, size: stageSize)
        }
        let videoAspect = videoSize.width / videoSize.height
        let stageAspect = stageSize.width / stageSize.height
        if videoAspect > stageAspect {
            let renderedH = stageSize.width / videoAspect
            let originY = (stageSize.height - renderedH) / 2.0
            return CGRect(x: 0, y: originY, width: stageSize.width, height: renderedH)
        } else {
            let renderedW = stageSize.height * videoAspect
            let originX = (stageSize.width - renderedW) / 2.0
            return CGRect(x: originX, y: 0, width: renderedW, height: stageSize.height)
        }
    }

    private func swiftUIAlignment(for assNumpad: Int) -> Alignment {
        switch assNumpad {
        case 1: return .bottomLeading
        case 2: return .bottom
        case 3: return .bottomTrailing
        case 4: return .leading
        case 5: return .center
        case 6: return .trailing
        case 7: return .topLeading
        case 8: return .top
        case 9: return .topTrailing
        default: return .bottom
        }
    }

    private func anchorUnitPoint(for assNumpad: Int) -> UnitPoint {
        switch assNumpad {
        case 1: return .bottomLeading
        case 2: return .bottom
        case 3: return .bottomTrailing
        case 4: return .leading
        case 5: return .center
        case 6: return .trailing
        case 7: return .topLeading
        case 8: return .top
        case 9: return .topTrailing
        default: return .bottom
        }
    }

    private func horizontalTextAlignment(for assNumpad: Int) -> TextAlignment {
        switch assNumpad {
        case 1, 4, 7: return .leading
        case 3, 6, 9: return .trailing
        default: return .center
        }
    }
}

// MARK: - Overlay Items

private enum OverlayItem: Identifiable {
    case bitmap(id: Int, image: SubtitleImage)
    case text(SubtitleTextBlock)

    var id: String {
        switch self {
        case .bitmap(let id, _): return "b\(id)"
        case .text(let block): return "t\(block.id)"
        }
    }
}

// MARK: - Width Cap

/// Offers its subview at most `maxWidth` and then takes the subview's own size, so a short caption
/// stays as wide as its text (unlike `.frame(maxWidth:)`, which expands to the width offered).
private struct SubtitleWidthCap: Layout {
    let maxWidth: CGFloat

    private func childProposal(_ proposal: ProposedViewSize) -> ProposedViewSize {
        let cap = max(1, maxWidth)
        return ProposedViewSize(width: min(proposal.width ?? cap, cap), height: nil)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let size = view.sizeThatFits(childProposal(proposal))
        return CGSize(width: min(size.width, max(1, maxWidth)), height: size.height)
    }

    func placeSubviews(in rect: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: rect.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: rect.width, height: rect.height)
        )
    }
}

// MARK: - Anchored Placement

/// Places its single subview so that `anchor` of the subview lands on `point`, then shifts it to
/// stay fully inside `bounds` (a sign anchored at the frame edge is pulled back on screen instead
/// of being cut off). The subview is offered at most the width of `bounds`.
private struct AnchoredSubtitleLayout: Layout {
    let anchor: UnitPoint
    let point: CGPoint
    let bounds: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in rect: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let view = subviews.first else { return }
        let maxWidth = max(1, bounds.width)
        let size = view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
        let w = min(size.width, maxWidth)
        let h = min(size.height, max(1, bounds.height))
        var x = point.x - anchor.x * w
        var y = point.y - anchor.y * h
        x = min(max(x, bounds.minX), bounds.maxX - w)
        y = min(max(y, bounds.minY), bounds.maxY - h)
        // `point`/`bounds` are in the overlay stage's space; `rect` is where this layout sits in it.
        view.place(
            at: CGPoint(x: rect.minX + x, y: rect.minY + y),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: w, height: h)
        )
    }
}

// MARK: - Text Cue Grouping

/// One drawn caption box: the text of one or more engine cues.
struct SubtitleTextBlock: Identifiable {
    let id: Int
    let runs: [SubtitleTextRun]
    let placement: SubtitleTextPlacement?
}

/// AetherEngine hands over one cue per ASS event, and every cue gets its own dark box. Typeset anime
/// subtitles split one visual line or sign across many events (karaoke templates emit one event per
/// character or syllable, signs are split per line and duplicated per border/blur layer), which drew
/// as rows of overlapping boxes. This folds the text cues active right now back into the boxes a
/// viewer reads. The server's ASS→WebVTT converter (`lune/internal/stream/ass.go`) applies the same
/// rules, so web and Apple TV read the same:
///
/// - identical text at the same point (duplicate layers) is drawn once; a repeated letter one glyph
///   apart ("door") is not a duplicate;
/// - unpositioned cues sharing an alignment are stacked in one box instead of overlapping;
/// - `\pos` cues on the same row are joined left to right. The engine drops whitespace-only events,
///   so the template's word-gap events never arrive and spaces are inferred from the gap between
///   neighbours versus their estimated glyph widths;
/// - when a line fades out while the next fades in at the same spot, only the incoming line (the
///   text that stays on screen longer) is shown;
/// - rows directly above/below each other become one multi-line box.
enum SubtitleTextGrouper {
    /// True when a source colour keeps at least ~4.5:1 contrast against the dark caption box.
    static func isLegibleOnDarkBox(_ c: SubtitleColor) -> Bool {
        func linear(_ v: UInt8) -> Double {
            let x = Double(v) / 255.0
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
        return luminance >= 0.18
    }

    private struct Piece {
        let cue: SubtitleCue
        let runs: [SubtitleTextRun]
        let plain: String
        let alignment: Int
        let position: CGPoint?
        let units: Double
        var id: Int { cue.id }
        var x: Double { Double(position?.x ?? 0) }
        var y: Double { Double(position?.y ?? 0) }
    }

    private struct Segment {
        var pieces: [Piece]
        /// The row's calibrated em (normalized width), used to estimate the text's edges.
        var em: Double = SubtitleTextGrouper.defaultEm
        var y: Double { pieces.map(\.y).reduce(0, +) / Double(max(1, pieces.count)) }
        /// Estimated left/right edges of the drawn text: each anchor sits `anchorFraction` of the
        /// way across its piece, so the first piece extends left of it and the last one right.
        var leftEdge: Double {
            guard let first = pieces.first else { return 0.5 }
            return first.x - SubtitleTextGrouper.anchorFraction(pieces) * first.units * em
        }
        var rightEdge: Double {
            guard let last = pieces.last else { return 0.5 }
            return last.x + (1 - SubtitleTextGrouper.anchorFraction(pieces)) * last.units * em
        }
        var midX: Double { (leftEdge + rightEdge) / 2 }
    }

    /// Normalized em used when a row is too short to calibrate (≈ 60px type at 1920 wide).
    private static let defaultEm = 0.031

    static func group(_ active: [SubtitleCue], allCues: [SubtitleCue]) -> [SubtitleTextBlock] {
        let ordered = active.sorted { ($0.startTime, $0.id) < ($1.startTime, $1.id) }
        var pieces: [Piece] = []
        for cue in ordered {
            guard let piece = makePiece(cue) else { continue }
            if pieces.contains(where: { isDuplicate($0, piece) }) { continue }
            pieces.append(piece)
        }

        var blocks: [SubtitleTextBlock] = []

        // Unpositioned: one box per alignment, lines in start order.
        var byAlignment: [(Int, [Piece])] = []
        for piece in pieces where piece.position == nil {
            if let i = byAlignment.firstIndex(where: { $0.0 == piece.alignment }) {
                byAlignment[i].1.append(piece)
            } else {
                byAlignment.append((piece.alignment, [piece]))
            }
        }
        for (alignment, group) in byAlignment {
            if group.count == 1, let only = group.first {
                // Exactly what the engine sent: ordinary dialogue is untouched.
                blocks.append(SubtitleTextBlock(id: only.id, runs: only.runs, placement: only.cue.placement))
                continue
            }
            blocks.append(SubtitleTextBlock(
                id: group.map(\.id).min() ?? 0,
                runs: joined(group.map(\.runs), separator: "\n"),
                placement: SubtitleTextPlacement(alignment: alignment, position: nil)
            ))
        }

        // Positioned: drop outgoing crossfaded lines, then rows, then rows stacked into signs.
        var positioned = pieces.filter { $0.position != nil }
        positioned = dropCrossfades(positioned, allCues: allCues)
        positioned.sort { ($0.y, $0.x) < ($1.y, $1.x) }
        var rows: [[Piece]] = []
        for piece in positioned {
            if let last = rows.last?.first, abs(last.y - piece.y) <= 0.035 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        var segments: [Segment] = []
        for row in rows {
            segments += splitRow(row.sorted { $0.x < $1.x })
        }
        segments.sort { $0.y < $1.y }

        var signs: [[Segment]] = []
        for segment in segments {
            if let i = signs.lastIndex(where: { sign in
                guard let last = sign.last else { return false }
                return segment.y - last.y <= 0.085 && abs(segment.midX - last.midX) <= 0.2
            }) {
                signs[i].append(segment)
            } else {
                signs.append([segment])
            }
        }

        for sign in signs {
            let ids = sign.flatMap { $0.pieces.map(\.id) }
            let lines = sign.map { joinedRow($0.pieces) }
            let placement: SubtitleTextPlacement
            if sign.count == 1, let segment = sign.first, segment.pieces.count == 1, let piece = segment.pieces.first {
                placement = SubtitleTextPlacement(alignment: piece.alignment, position: piece.position)
            } else {
                placement = joinedPlacement(sign)
            }
            blocks.append(SubtitleTextBlock(id: ids.min() ?? 0, runs: joined(lines, separator: "\n"), placement: placement))
        }
        return blocks
    }

    /// Where a sign joined from several events goes. It keeps the side its events are anchored on:
    /// a left-aligned title starts at its left edge and a right-aligned one ends at its right edge
    /// (the box is wider than the source glyphs, so anchoring the centre would shift it), and a
    /// stacked sign keeps its top or bottom line where the script put it. Mixed anchors centre.
    private static func joinedPlacement(_ sign: [Segment]) -> SubtitleTextPlacement {
        let alignments = Set(sign.flatMap { $0.pieces.map(\.alignment) })
        // 0 left, 1 centre, 2 right
        let column = alignments.isSubset(of: [1, 4, 7]) ? 0 : alignments.isSubset(of: [3, 6, 9]) ? 2 : 1
        // 0 bottom (\an1-3), 1 middle, 2 top (\an7-9)
        let band = alignments.isSubset(of: [1, 2, 3]) ? 0 : alignments.isSubset(of: [7, 8, 9]) ? 2 : 1

        let left = sign.map(\.leftEdge).min() ?? 0.5
        let right = sign.map(\.rightEdge).max() ?? 0.5
        let x = column == 0 ? left : column == 2 ? right : (left + right) / 2
        let topY = sign.first?.y ?? 0.5
        let bottomY = sign.last?.y ?? 0.5
        let y = band == 0 ? bottomY : band == 2 ? topY : (topY + bottomY) / 2
        return SubtitleTextPlacement(alignment: 1 + column + 3 * band, position: CGPoint(x: x, y: y))
    }

    private static func makePiece(_ cue: SubtitleCue) -> Piece? {
        let runs: [SubtitleTextRun]
        switch cue.body {
        case .text(let plain): runs = [SubtitleTextRun(text: plain, color: nil)]
        case .richText(let r): runs = r
        case .image: return nil
        }
        let plain = runs.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !plain.isEmpty else { return nil }
        return Piece(
            cue: cue,
            runs: runs,
            plain: plain,
            alignment: cue.placement?.alignment ?? 2,
            position: cue.placement?.position,
            units: textUnits(plain)
        )
    }

    /// Layer copies sit on the same point; a repeated letter in a per-character line is a glyph apart.
    private static func isDuplicate(_ a: Piece, _ b: Piece) -> Bool {
        guard a.plain == b.plain, a.alignment == b.alignment else { return false }
        switch (a.position, b.position) {
        case (nil, nil):
            return true
        case (.some, .some):
            return abs(a.x - b.x) <= 0.004 && abs(a.y - b.y) <= 0.006
        default:
            return false
        }
    }

    // MARK: Crossfades

    private static func dropCrossfades(_ pieces: [Piece], allCues: [SubtitleCue]) -> [Piece] {
        var persistCache: [Int: Double] = [:]
        func stays(_ p: Piece) -> Double {
            if let v = persistCache[p.id] { return v }
            let v = persistence(of: p, in: allCues)
            persistCache[p.id] = v
            return v
        }
        var covered = Set<Int>()
        var outgoingEnds: [Double] = []
        for (i, a) in pieces.enumerated() {
            let wa = a.units * defaultEm
            for (j, b) in pieces.enumerated() where i != j && a.plain != b.plain {
                guard abs(a.y - b.y) <= 0.035 else { continue }
                let wb = b.units * defaultEm
                let narrow = min(wa, wb)
                let overlap = min(a.x + wa / 2, b.x + wb / 2) - max(a.x - wa / 2, b.x - wb / 2)
                guard overlap > 0.5 * narrow, abs(a.x - b.x) < 0.5 * narrow + 0.003 else { continue }
                if stays(b) > stays(a) {
                    covered.insert(i)
                    outgoingEnds.append(stays(a))
                    break
                }
            }
        }
        guard !outgoingEnds.isEmpty else { return pieces }
        return pieces.enumerated().compactMap { i, p in
            if covered.contains(i) { return nil }
            let s = stays(p)
            if outgoingEnds.contains(where: { abs(s - $0) < 0.06 }) { return nil }
            return p
        }
    }

    /// When this piece's text leaves its spot: the end of the chain of same-text cues at the same
    /// point that follow it without a gap (karaoke char → highlight → base events of a syllable).
    private static func persistence(of piece: Piece, in allCues: [SubtitleCue]) -> Double {
        var end = piece.cue.endTime
        let chain = allCues
            .filter { $0.startTime >= piece.cue.startTime && $0.placement?.position != nil }
            .sorted { $0.startTime < $1.startTime }
        for cue in chain {
            if cue.startTime > end + 0.05 { break }
            guard let pos = cue.placement?.position,
                  abs(Double(pos.x) - piece.x) <= 0.004, abs(Double(pos.y) - piece.y) <= 0.006,
                  cue.endTime > end,
                  makePiece(cue)?.plain == piece.plain else { continue }
            end = cue.endTime
        }
        return end
    }

    // MARK: Rows & spacing

    /// Splits a row where two neighbours are far apart (two separate signs at the same height).
    private static func splitRow(_ row: [Piece]) -> [Segment] {
        let em = calibratedEm(row)
        var out: [Segment] = [Segment(pieces: [], em: em)]
        for (i, piece) in row.enumerated() {
            if i > 0, gap(row, i - 1, em: em) > 2.5 * em {
                out.append(Segment(pieces: [], em: em))
            }
            out[out.count - 1].pieces.append(piece)
        }
        return out
    }

    private static func joinedRow(_ row: [Piece]) -> [SubtitleTextRun] {
        let em = calibratedEm(row)
        var runs: [SubtitleTextRun] = []
        for (i, piece) in row.enumerated() {
            if i > 0 {
                let prev = row[i - 1]
                // Width estimates err in proportion to the glyphs involved, so wider pairs need a
                // slightly wider gap before it reads as a space.
                let threshold = em * (0.12 + 0.04 * expected(row, i - 1))
                if gap(row, i - 1, em: em) > threshold, !prev.plain.hasSuffix(" "), !piece.plain.hasPrefix(" ") {
                    runs.append(SubtitleTextRun(text: " ", color: nil))
                }
            }
            runs += piece.runs
        }
        return runs
    }

    private static func anchorFraction(_ row: [Piece]) -> Double {
        guard let first = row.first, row.allSatisfy({ $0.alignment == first.alignment }) else { return 0.5 }
        switch first.alignment {
        case 1, 4, 7: return 0
        case 3, 6, 9: return 1
        default: return 0.5
        }
    }

    /// Anchor-to-anchor distance of neighbours i and i+1 without a space, in ems.
    private static func expected(_ row: [Piece], _ i: Int) -> Double {
        let ax = anchorFraction(row)
        return (1 - ax) * row[i].units + ax * row[i + 1].units
    }

    private static func gap(_ row: [Piece], _ i: Int, em: Double) -> Double {
        (row[i + 1].x - row[i].x) - em * expected(row, i)
    }

    /// The row's em size: lower quartile of the implied sizes (most neighbours sit inside a word),
    /// within the range of real caption sizes.
    private static func calibratedEm(_ row: [Piece]) -> Double {
        var implied: [Double] = []
        for i in row.indices.dropLast() {
            let e = expected(row, i)
            if e > 0 { implied.append((row[i + 1].x - row[i].x) / e) }
        }
        guard implied.count >= 3 else { return defaultEm }
        implied.sort()
        return min(max(implied[implied.count / 4], 0.015), 0.06)
    }

    /// Approximate width in ems for proportional Latin fonts; CJK/full-width glyphs are 1em.
    private static func textUnits(_ s: String) -> Double {
        s.unicodeScalars.reduce(0) { $0 + glyphEm($1) }
    }

    private static func glyphEm(_ scalar: Unicode.Scalar) -> Double {
        let v = scalar.value
        if (0x1100...0x115F).contains(v) || (0x2E80...0xA4CF).contains(v) || (0xAC00...0xD7A3).contains(v) ||
            (0xF900...0xFAFF).contains(v) || (0xFF00...0xFF60).contains(v) || (0x3000...0x303F).contains(v) {
            return 1
        }
        let c = Character(scalar)
        switch c {
        case " ": return 0.28
        case "i", "j", "l", "!", "'", ",", ".", ":", ";", "|", "`", "\u{2019}", "\u{2018}": return 0.28
        case "f", "t", "r", "I", "(", ")", "[", "]", "-", "\"", "/", "\u{201C}", "\u{201D}": return 0.36
        case "m", "w": return 0.78
        case "M", "W": return 0.92
        case "J": return 0.45
        default: break
        }
        if ("A"..."Z").contains(c) { return 0.68 }
        if ("0"..."9").contains(c) { return 0.55 }
        if ("a"..."z").contains(c) { return 0.52 }
        return 0.55
    }

    private static func joined(_ groups: [[SubtitleTextRun]], separator: String) -> [SubtitleTextRun] {
        var out: [SubtitleTextRun] = []
        for (i, group) in groups.enumerated() {
            if i > 0 { out.append(SubtitleTextRun(text: separator, color: nil)) }
            out += group
        }
        return out
    }
}
