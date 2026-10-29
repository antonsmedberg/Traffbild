// "Nästa serie": the band 8 series in 10 land in, said plainly however narrow it is.

import Testing
@testable import Traffbild

@Suite("Nästa serie")
struct NextSeriesTests {
    @Test("the band reads as a range, or as one total when it has narrowed to one", arguments: [
        (44, 48, "8 av 10 serier: 44–48"),
        (50, 50, "8 av 10 serier blir 50"),
    ])
    func band(p10: Int, p90: Int, expected: String) {
        #expect(NextSeries.band(p10: p10, p90: p90) == expected)
    }
}
