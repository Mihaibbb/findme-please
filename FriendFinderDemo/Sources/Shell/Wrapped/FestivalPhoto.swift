import SwiftUI
import UIKit

/// The festival's own photos on the recap cards. They are the festival's, not the repository's:
/// the files sit in `Shell/Wrapped/FestivalPhotos/` (ignored by git) and are bundled into a local
/// build. A host app supplies its own, named in `FestivalBrand.photos`. A missing file gives
/// `nil`, and the card then draws its geometric pattern instead, so a clean clone builds and
/// looks finished without them.
enum FestivalPhoto {
    static func image(named name: String) -> Image? {
        guard !name.isEmpty,
              let url = Bundle.main.url(forResource: name, withExtension: "jpg"),
              let image = UIImage(contentsOfFile: url.path)
        else { return nil }
        return Image(uiImage: image)
    }
}
