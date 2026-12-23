import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// Underlined words as a picture to send to someone. It is only drawn when it is sent.
nonisolated struct Quote: Transferable, Sendable {
    let text: String
    let title: String
    let author: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { quote in try await quote.picture() }
            .suggestedFileName { "\($0.title).png" }
    }

    @MainActor private func picture() throws -> Data {
        let renderer = ImageRenderer(content: QuoteCard(quote: self))
        renderer.scale = 3
        guard let data = renderer.uiImage?.pngData() else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}

/// The words on paper, with the ribbon hanging down. The same as on Bogreol's web page.
private struct QuoteCard: View {
    let quote: Quote

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // As large as there is room for.
            ViewThatFits(in: .vertical) {
                ForEach([30, 26, 22, 19, 16, 13], id: \.self) { size in words(CGFloat(size)) }
                words(11)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.bottom, 24)
            Text(quote.title).font(.custom("SchibstedGrotesk-Regular", fixedSize: 11.5)).fontWeight(.medium).lineLimit(1)
            Text(quote.author).font(.custom("SchibstedGrotesk-Regular", fixedSize: 11)).foregroundStyle(Color(hex: 0x6B6B6B)).lineLimit(1).padding(.top, 4)
        }
        .foregroundStyle(Color(hex: 0x242424))
        .padding(.horizontal, 38).padding(.top, 110).padding(.bottom, 34)
        .frame(width: 360, height: 450, alignment: .topLeading)
        .background(alignment: .topTrailing) { Image(.ribbon).resizable().scaledToFit().frame(height: 84).padding(.trailing, 38).offset(y: -6) }
        .background { PaperView(print: Paper.paper.print(.light)) }
        .clipped()
        .environment(\.colorScheme, .light)
    }

    private func words(_ size: CGFloat) -> some View {
        Text(quote.text).font(.custom("Literata-Regular", fixedSize: size)).lineSpacing(size * 0.2).frame(maxWidth: .infinity, alignment: .leading)
    }
}
