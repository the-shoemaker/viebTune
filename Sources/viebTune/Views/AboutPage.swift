import SwiftUI

/// The record, the version, and what every version brought.
struct AboutPage: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 34) {
                VStack(spacing: 6) {
                    Record().frame(width: 132, height: 132).padding(.bottom, 16)
                    Text(AppInfo.name).font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Text("Version \(AppInfo.version)").font(.system(size: 15, weight: .medium)).monospacedDigit().textSelection(.enabled)
                    Text("Released \(Release.latest.date)").font(.system(size: 13)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 16) {
                    Text("What’s New").font(.system(size: 19, weight: .bold)).accessibilityAddTraits(.isHeader)
                    ForEach(Release.all) { ReleaseCard(release: $0) }
                }
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 20).padding(.top, 26).padding(.bottom, 34)
            .frame(maxWidth: .infinity)
            .background(alignment: .top) { glow }
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
    }

    /// The colours of the icon, as light behind the record.
    private var glow: some View {
        ZStack {
            RadialGradient(colors: [Color(red: 0.27, green: 0.33, blue: 0.47).opacity(0.75), .clear], center: .init(x: 0.38, y: 0.3), startRadius: 0, endRadius: 300)
            RadialGradient(colors: [Color(red: 0.72, green: 0.42, blue: 0.36).opacity(0.4), .clear], center: .init(x: 0.66, y: 0.42), startRadius: 0, endRadius: 250)
        }
        .frame(height: 460)
        .mask { LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom) }
        .padding(.top, -120)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct ReleaseCard: View {
    let release: Release

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(release.headline).font(.system(size: 17, weight: .semibold))
                    Spacer(minLength: 12)
                    Text(release.version).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 9).padding(.vertical, 3).background(.primary.opacity(0.1), in: .capsule)
                }
                Text(release.date).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            ForEach(release.groups) { group in
                VStack(alignment: .leading, spacing: 9) {
                    Label(group.kind.title, systemImage: group.kind.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(group.notes, id: \.self) { note in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Circle().fill(.tertiary).frame(width: 4, height: 4).offset(y: -4)
                            Text(note).font(.system(size: 14)).lineSpacing(2.5).fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.055), in: .rect(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.primary.opacity(0.06)) }
    }
}
