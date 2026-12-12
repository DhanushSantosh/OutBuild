import SwiftUI

/// Preserves selection while moving between a shared canvas and a full-width reader.
struct AdaptiveReader<ListContent: View, Detail: View>: View {
    let returnLabel: String
    @Binding var reading: Bool
    @ViewBuilder let list: () -> ListContent
    @ViewBuilder let detail: () -> Detail
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.width >= 690 && !textSize.isAccessibilitySize {
                HStack(spacing: 0) {
                    list()
                        .frame(width: min(310, max(220, geometry.size.width * 0.32)))
                    Divider()
                    detail()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if reading {
                VStack(spacing: 0) {
                    HStack {
                        Button(returnLabel, systemImage: "chevron.backward") { reading = false }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    Divider()
                    detail()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                list()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(OutBuildTheme.editorialCanvas)
    }
}
