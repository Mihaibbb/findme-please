import SwiftUI
import UIKit

// The part of the sponsor report that needs UIKit: the system share sheet.

struct ShareFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet for a file.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: Export

/// The report as one tall PNG, through `ImageRenderer`, dark, 390 pt wide at 3x.
enum ReportExport {
    @MainActor
    static func image(_ report: SponsorReport) -> UIImage? {
        let renderer = ImageRenderer(content: SponsorReportImage(report: report))
        renderer.scale = 3
        return renderer.uiImage
    }

    @MainActor
    static func writeToTemporary(_ report: SponsorReport) -> URL? {
        write(report, in: FileManager.default.temporaryDirectory)
    }

    @MainActor
    static func writeToDocuments(_ report: SponsorReport) -> URL? {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        return write(report, in: documents)
    }

    @MainActor
    private static func write(_ report: SponsorReport, in directory: URL) -> URL? {
        guard let data = image(report)?.pngData() else { return nil }
        let url = directory.appendingPathComponent("raport-sponsor-demo.png")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
