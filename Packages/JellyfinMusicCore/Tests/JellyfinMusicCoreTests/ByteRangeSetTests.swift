import Foundation
@testable import JellyfinMusicCore
import Testing

@Suite("Byte range set")
struct ByteRangeSetTests {
    @Test func mergesOverlapsAndNeighbours() {
        var set = ByteRangeSet()
        set.insert(10..<20)
        set.insert(30..<40)
        #expect(set.ranges == [10..<20, 30..<40])
        // Touching on both sides: one range.
        set.insert(20..<30)
        #expect(set.ranges == [10..<40])
        // Overlapping the start, and one past the end.
        set.insert(5..<12)
        set.insert(50..<60)
        #expect(set.ranges == [5..<40, 50..<60])
        // Covering several ranges at once.
        set.insert(0..<100)
        #expect(set.ranges == [0..<100])
        #expect(set.byteCount == 100)
    }

    @Test func emptyRangesChangeNothing() {
        var set = ByteRangeSet([10..<20])
        set.insert(15..<15)
        set.insert(50..<50)
        #expect(set.ranges == [10..<20])
        #expect(ByteRangeSet().isEmpty)
        #expect(ByteRangeSet([7..<7]).isEmpty)
    }

    @Test func unsortedInputIsSortedAndMerged() {
        let set = ByteRangeSet([40..<50, 0..<10, 10..<15, 45..<60, 30..<31])
        #expect(set.ranges == [0..<15, 30..<31, 40..<60])
        #expect(set.byteCount == 15 + 1 + 20)
    }

    @Test func containsWholeRangesOnly() {
        let set = ByteRangeSet([10..<20, 30..<40])
        #expect(set.contains(10..<20))
        #expect(set.contains(12..<18))
        #expect(set.contains(30..<40))
        #expect(!set.contains(9..<12))
        #expect(!set.contains(18..<21))
        // Spanning a hole.
        #expect(!set.contains(15..<35))
        #expect(set.contains(25..<25))
        #expect(set.contains(10))
        #expect(set.contains(19))
        #expect(!set.contains(20))
        #expect(!set.contains(9))
    }

    @Test func firstMissingFindsHolesWithinTheBound() {
        let set = ByteRangeSet([10..<20, 30..<40])
        #expect(set.firstMissing(from: 0, below: 100) == 0)
        #expect(set.firstMissing(from: 10, below: 100) == 20)
        #expect(set.firstMissing(from: 25, below: 100) == 25)
        #expect(set.firstMissing(from: 30, below: 100) == 40)
        // Everything up to the bound is there.
        #expect(set.firstMissing(from: 12, below: 20) == nil)
        #expect(set.firstMissing(from: 30, below: 40) == nil)
        #expect(set.firstMissing(from: 30, below: 41) == 40)
        // An offset at or past the bound.
        #expect(set.firstMissing(from: 50, below: 50) == nil)
        #expect(set.firstMissing(from: 60, below: 50) == nil)
        #expect(ByteRangeSet().firstMissing(from: 5, below: 6) == 5)
    }

    @Test func nextStartIsWhereAHoleEnds() {
        let set = ByteRangeSet([10..<20, 30..<40])
        #expect(set.nextStart(after: 0) == 10)
        #expect(set.nextStart(after: 20) == 30)
        #expect(set.nextStart(after: 10) == 30)
        #expect(set.nextStart(after: 30) == nil)
        #expect(set.nextStart(after: 45) == nil)
    }
}
