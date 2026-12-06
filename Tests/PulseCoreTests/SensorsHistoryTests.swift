import Testing
@testable import PulseCore

@Suite struct TemperatureTests {
    @Test func socIsTheDieSensorsAndBrokenReadingsAreDropped() {
        let t = TemperatureSummary(sensors: ["PMU tdie1": 40, "PMU2 tdie3": 60, "PMU tdev2": 90, "NAND CH0 temp": 33,
                                             "gas gauge battery": 27, "PMU tdie9": 0, "PMU tdie10": 400])
        #expect(t.socMax == 60)
        #expect(t.socAverage == 50)
        #expect(t.ssd == 33)
        #expect(t.battery == 27)
    }

    @Test func noSensorsMeansUnknownNotZero() {
        let t = TemperatureSummary(sensors: [:])
        #expect(t.socMax == nil && t.socAverage == nil && t.ssd == nil && t.battery == nil)
    }
}

@Suite struct BatteryTests {
    /// Values read from this Mac on 2026-11-12.
    @Test func healthTemperatureAndEstimate() throws {
        let b = BatterySnapshot(registry: ["CurrentCapacity": 80, "AppleRawMaxCapacity": 6145, "DesignCapacity": 6249,
                                           "CycleCount": 12, "Temperature": 3002, "IsCharging": false,
                                           "ExternalConnected": true, "InstantAmperage": 0, "Voltage": 12375, "TimeRemaining": 65535])
        #expect(b.percent == 80 && b.cycleCount == 12 && b.pluggedIn && !b.isCharging)
        #expect(abs(try #require(b.healthPercent) - 98.336) < 0.01)  // no nominal key here: the raw one stands in
        #expect(b.temperatureC == 30.02)
        #expect(b.minutesRemaining == nil)  // 65535 = still estimating
        #expect(b.dischargeWatts == nil)    // not draining
    }

    @Test func drainingBatteryShowsWatts() throws {
        let b = BatterySnapshot(registry: ["Voltage": 12000, "InstantAmperage": -1500, "TimeRemaining": 245])
        #expect(abs(try #require(b.dischargeWatts) - 18.0) < 0.001)
        #expect(b.minutesRemaining == 245)
    }

    /// This Mac on 2026-11-18, System Settings → Battery Health showing Maximum Capacity 100 %: the nominal key gives
    /// 101.2 %, shown as 100 %; the raw key (98.8 %) must not win while the nominal one is there.
    @Test func healthIsSettingsMaximumCapacity() throws {
        let b = BatterySnapshot(registry: ["NominalChargeCapacity": 6327, "AppleRawMaxCapacity": 6175, "DesignCapacity": 6249,
                                           "CycleCount": 13, "DesignCycleCount9C": 1000])
        #expect(b.healthPercent == 100)
        #expect(b.cycleCount == 13 && b.designCycles == 1000)
        #expect(b.chargeLimitPercent == nil)  // the registry has no limit; ChargeLimit reads it
    }

    @Test func aWornBatteryShowsItsNominalShare() throws {
        let b = BatterySnapshot(registry: ["NominalChargeCapacity": 5000, "AppleRawMaxCapacity": 4900, "DesignCapacity": 6250,
                                           "DesignCycleCount9C": 0])
        #expect(abs(try #require(b.healthPercent) - 80) < 0.001)
        #expect(b.designCycles == nil)  // 0 is "not given", never "of 0 cycles"
    }

    @Test func zeroDesignCapacityGivesNoHealth() {
        #expect(BatterySnapshot(registry: ["AppleRawMaxCapacity": 100, "DesignCapacity": 0]).healthPercent == nil)
    }
}

@Suite struct RingBufferTests {
    @Test func keepsOnlyTheNewestCapacityPointsOldestFirst() {
        var r = RingBuffer(capacity: 3)
        for i in 1...5 { r.append(.init(t: Double(i), v: Double(i))) }
        #expect(r.count == 3)
        #expect(r.points.map(\.t) == [3, 4, 5])
    }

    /// History's 1 h range: 720 points drawn as 240. The numbers beside the chart come from all 720 — the chart's
    /// buckets keep their max, so a min or a mean taken from them reads high.
    @Test func summaryReadsEveryPointNotTheChartsBuckets() throws {
        var r = RingBuffer(capacity: 17_280)
        for i in 0..<720 { r.append(.init(t: Double(i * 5), v: i % 2 == 0 ? 10 : 90)) }
        r.append(.init(t: 3600, v: 30))
        let s = try #require(r.summary(since: 0))
        #expect(s.min == 10 && s.max == 90 && s.last == 30)
        #expect(abs(s.mean - (360 * 10 + 360 * 90 + 30) / 721) < 1e-9)
        #expect(r.summary(since: 3601) == nil, "nothing in range is unknown, not zero")
    }

    @Test func runsFilterByTimeAndKeepSpikesWhenDownsampling() {
        var r = RingBuffer(capacity: 100)
        for i in 0..<10 { r.append(.init(t: Double(i), v: i == 4 ? 99 : 1)) }
        #expect(r.runs(since: 7, maxPoints: 100).map { $0.map(\.t) } == [[7, 8, 9]])
        let w = r.runs(since: 0, maxPoints: 5)
        #expect(w.count == 1 && w[0].count == 5)
        #expect(w[0].map(\.v).contains(99))
        #expect(r.runs(since: 10, maxPoints: 5).isEmpty, "nothing in range draws nothing")
    }

    /// The Mac asleep from 10:00 to 18:00: one line from 9.8 GB to 14 GB across those hours would show a climb nobody
    /// measured. The readings on each side are separate runs, and no bucket mixes the two.
    @Test func aGapLongerThanSixStepsSplitsTheLine() {
        var r = RingBuffer(capacity: 17_280)
        for i in 0..<10 { r.append(.init(t: Double(i * 5), v: 9.8)) }                 // before the sleep
        for i in 0..<10 { r.append(.init(t: 8 * 3600 + Double(i * 5), v: 14)) }       // after it
        let runs = r.runs(since: 0, maxPoints: 240)
        #expect(runs.count == 2)
        #expect(runs[0].allSatisfy { $0.v == 9.8 } && runs[1].allSatisfy { $0.v == 14 })
        let squeezed = r.runs(since: 0, maxPoints: 4)   // bucket size 5: the buckets stop at the gap
        #expect(squeezed.map { $0.map(\.v) } == [[9.8, 9.8], [14, 14]])
        // A slow sample or two (6 s while a window is open, 20 s at worst) is not a gap.
        var slow = RingBuffer(capacity: 10)
        for t in [0.0, 6, 12, 32, 38] { slow.append(.init(t: t, v: 1)) }
        #expect(slow.runs(since: 0, maxPoints: 240).count == 1)
    }

    /// T53: History's chart is drawn again only when its points change. Samples landing between two 15 s steps leave
    /// the chart's points exactly as they were; the next step brings them in.
    @Test func theChartsPointsHoldStillBetweenRefreshSteps() {
        #expect(HistoryPlot.end(now: 1_000_007) == 999_990 + 15 && HistoryPlot.end(now: 1_000_005) == 1_000_005)
        #expect(HistoryPlot.end(now: 1_000_004.9) == 999_990)
        var r = RingBuffer(capacity: 17_280)
        for i in 0..<720 { r.append(.init(t: 1_000_000 - 3600 + Double(i * 5), v: Double(i % 7))) }
        func chart(at now: Double) -> [[RingBuffer.Point]] {
            let end = HistoryPlot.end(now: now)
            return r.runs(since: end - 3600, until: end, maxPoints: 240)
        }
        let drawn = chart(at: 1_000_006)
        #expect(drawn.joined().allSatisfy { $0.t < 1_000_005 })
        r.append(.init(t: 1_000_005, v: 99))
        r.append(.init(t: 1_000_010, v: 99))
        #expect(chart(at: 1_000_011) == drawn, "two new samples inside the step do not change the chart")
        #expect(chart(at: 1_000_020) != drawn)
        #expect(chart(at: 1_000_020).joined().contains { $0.v == 99 }, "the next step shows them")
    }
}

@Suite struct HistoryCardTests {
    /// A Mac (or a sandboxed build) that never gives this reading: "the first points appear within seconds" was a
    /// promise the card could not keep. After the first sample it says the value could not be read.
    @Test func aMetricThatIsNeverReadSaysSoInsteadOfCollectingForever() {
        #expect(HistoryCard.state(drawn: 0, current: nil, samples: 500) == .notRead)
        #expect(HistoryCard.state(drawn: 0, current: nil, samples: 2) == .notRead)
    }

    @Test func collectingOnlyWhileReadingsArrive() {
        #expect(HistoryCard.state(drawn: 0, current: 42, samples: 1) == .collecting)
        #expect(HistoryCard.state(drawn: 1, current: 42, samples: 3) == .collecting)
        // CPU is nil on the very first sample by design (it compares two readings): not "could not be read".
        #expect(HistoryCard.state(drawn: 0, current: nil, samples: 1) == .collecting)
        #expect(HistoryCard.state(drawn: 0, current: nil, samples: 0) == .collecting)
    }

    /// Readings already in the range are drawn even when the latest sample missed one.
    @Test func readingsInRangeAreDrawn() {
        #expect(HistoryCard.state(drawn: 2, current: nil, samples: 900) == .chart)
    }
}

@Suite struct HistoryStepTests {
    /// The clock set back an hour at 12:00: comparing with the 12:00 point skipped every sample until 13:00 — History
    /// stood still for an hour. Now the sample is recorded and the hour of points in the future is dropped.
    @Test func aClockSetBackKeepsRecording() {
        let noon = 43_200.0
        #expect(HistoryStep.decide(now: noon - 3600, last: noon, step: 5) == .rewind)
        var r = RingBuffer(capacity: 100)
        for t in stride(from: noon - 7200, through: noon, by: 600) { r.append(.init(t: t, v: 1)) }
        r.dropPoints(from: noon - 3600)
        #expect(r.points.map(\.t) == [noon - 7200, noon - 6600, noon - 6000, noon - 5400, noon - 4800, noon - 4200])
        r.append(.init(t: noon - 3600, v: 2))
        #expect(r.points.last == .init(t: noon - 3600, v: 2))
    }

    @Test func oneStepApartWithHalfASecondOfSlack() {
        #expect(HistoryStep.decide(now: 100, last: nil, step: 5) == .record)
        #expect(HistoryStep.decide(now: 104.5, last: 100, step: 5) == .record)
        #expect(HistoryStep.decide(now: 104.4, last: 100, step: 5) == .skip)
        #expect(HistoryStep.decide(now: 100, last: 100, step: 5) == .skip)
    }

    /// Dropping from a full ring keeps the oldest-first order and the capacity.
    @Test func dropPointsOnAFullRing() {
        var r = RingBuffer(capacity: 4)
        for i in 1...6 { r.append(.init(t: Double(i), v: 0)) }      // holds 3, 4, 5, 6; head is not 0
        r.dropPoints(from: 5)
        #expect(r.points.map(\.t) == [3, 4])
        for i in 7...9 { r.append(.init(t: Double(i), v: 0)) }
        #expect(r.points.map(\.t) == [4, 7, 8, 9] && r.count == 4)
    }
}

