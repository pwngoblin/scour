import SwiftUI
import AppKit
import ScourCore

struct TreemapView: View {
    let node: FSNode
    @Binding var hovered: UUID?
    let checked: Set<UUID>
    let selected: UUID?
    let select: (FSNode) -> Void
    let open: (FSNode) -> Void

    private static let hues: [Double] = [0.60, 0.50, 0.75, 0.38, 0.92, 0.08, 0.14, 0.66, 0.44, 0.83]

    var body: some View {
        GeometryReader { geo in
            let items = Array(node.children.prefix(60))
            let weights = items.map { Double($0.size) } + (node.otherSize > 0 ? [Double(node.otherSize)] : [])
            let rects = Treemap.layout(weights, in: CGRect(origin: .zero, size: geo.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, c in
                    let r = rects[i].insetBy(dx: 1.5, dy: 1.5)
                    if r.width > 2 && r.height > 2 {
                        tile(c, hue: Self.hues[i % Self.hues.count], rect: r)
                    }
                }
                if node.otherSize > 0, let r = rects.last?.insetBy(dx: 1.5, dy: 1.5), r.width > 2, r.height > 2 {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.quaternary.opacity(0.6))
                        .overlay(alignment: .topLeading) {
                            if r.width > 80 && r.height > 36 {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(node.otherCount.formatted()) smaller items").font(.caption.weight(.medium))
                                    Text(Fmt.bytes(node.otherSize)).font(.caption2.monospacedDigit())
                                }
                                .foregroundStyle(.secondary).padding(8)
                            }
                        }
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                }
            }
        }
        .animation(.smooth(duration: 0.25), value: node.id)
    }

    private func fill(_ hue: Double, depth: Int, lit: Bool) -> Color {
        Color(hue: hue, saturation: depth == 0 ? 0.62 : 0.5, brightness: (depth == 0 ? 0.44 : 0.48) + (lit ? 0.06 : 0))
    }

    private func tile(_ c: FSNode, hue: Double, rect r: CGRect) -> some View {
        let isHover = hovered == c.id
        let isChecked = checked.contains(c.id)
        let isSel = selected == c.id
        let showLabel = r.width > 64 && r.height > 34
        // Peek one level into big folders so large nested items are visible without drilling.
        let nested = c.isDirectory && r.width > 150 && r.height > 110 && !c.children.isEmpty
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(fill(hue, depth: 0, lit: isHover))
            if nested {
                let inner = CGRect(x: 5, y: 40, width: r.width - 10, height: r.height - 45)
                let kids = Array(c.children.prefix(14))
                let rs = Treemap.layout(kids.map { Double($0.size) }, in: inner)
                ForEach(Array(kids.enumerated()), id: \.element.id) { k, kid in
                    let kr = rs[k].insetBy(dx: 1, dy: 1)
                    if kr.width > 2 && kr.height > 2 {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(fill(hue, depth: 1, lit: false).opacity(checked.contains(kid.id) ? 1 : 0.85))
                            .overlay(alignment: .topLeading) {
                                if kr.width > 56 && kr.height > 20 {
                                    Text(kid.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                                        .foregroundStyle(.white).padding(.horizontal, 4).padding(.top, 3)
                                }
                            }
                            .frame(width: kr.width, height: kr.height)
                            .offset(x: kr.minX, y: kr.minY)
                            .help("\(kid.name) · \(Fmt.bytes(kid.size))")
                    }
                }
            }
            if showLabel {
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(Fmt.bytes(c.size)).font(.system(size: 11).monospacedDigit()).opacity(0.85)
                }
                .foregroundStyle(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                .padding(8)
            }
            if isChecked {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.red.opacity(0.28))
                Image(systemName: "trash.fill").font(.caption).foregroundStyle(.white).padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isChecked ? Color.red : (isSel ? Color.white : Color.white.opacity(0.12)),
                              lineWidth: isChecked || isSel ? 2.5 : 1)
        }
        .frame(width: r.width, height: r.height)
        .contentShape(Rectangle())
        .offset(x: r.minX, y: r.minY)
        .onHover { hovered = $0 ? c.id : (hovered == c.id ? nil : hovered) }
        .onTapGesture(count: 2) { open(c) }
        .onTapGesture { select(c) }
        .contextMenu { RevealMenu(url: c.url) }
        .help("\(c.name) · \(Fmt.bytes(c.size))")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(c.name), \(Fmt.bytes(c.size))\(isChecked ? ", selected for Trash" : "")")
        .accessibilityAddTraits(isSel ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Open") { open(c) }
        .accessibilityAction(named: "Select") { select(c) }
    }
}
