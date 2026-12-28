extension PixelSize {
    /// The size to capture for a display of this many real pixels: at most `maxLongSide` on the
    /// long side, never larger than the display, and even, because NV12 stores color for 2x2 blocks.
    /// Nil if the display has no usable size.
    public func scaledForCapture(maxLongSide: Int = 1920) -> PixelSize? {
        guard width >= 2, height >= 2, maxLongSide >= 2 else { return nil }
        let scale = min(1, Double(maxLongSide) / Double(max(width, height)))

        func fit(_ side: Int) -> Int {
            let nearestEven = Int((Double(side) * scale / 2).rounded()) * 2
            let largestEven = min(side, maxLongSide) / 2 * 2
            return max(2, min(nearestEven, largestEven))
        }
        return PixelSize(width: fit(width), height: fit(height))
    }
}
