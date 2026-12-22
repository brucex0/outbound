import SwiftUI

struct BathroomScaleIcon: View {
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 17
    private let size: CGFloat?

    init(size: CGFloat? = nil) {
        self.size = size
    }

    var body: some View {
        let dimension = size ?? textSize
        Image(decorative: "BathroomScale")
            .resizable()
            .scaledToFit()
            .frame(width: dimension, height: dimension)
    }
}
