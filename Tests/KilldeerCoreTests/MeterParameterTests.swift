import XCTest
@testable import KilldeerCore

final class MeterParameterOrderTests: XCTestCase {
    func testNothingStoredGivesTheDefaultOrder() {
        XCTAssertEqual(MeterParameterOrder.parse(nil), [
            .cpu, .temperature, .memory, .swap, .loadAverage, .busiestCore,
            .networkIn, .networkOut, .internetIn, .internetOut, .lanIn, .lanOut,
        ])
        XCTAssertEqual(MeterParameterOrder.parse([]), MeterParameterOrder.default)
    }

    func testAStoredOrderIsKept() {
        XCTAssertEqual(MeterParameterOrder.parse(["swap", "memory", "cpu", "temperature"]).prefix(4),
                       [.swap, .memory, .cpu, .temperature])
    }

    func testAnOrderStoredBeforeTheNetworkFiguresKeepsItsLeadAndGetsThemAfter() {
        // Arrange: what an older build wrote, with the four figures it knew.
        let stored = ["memory", "cpu", "swap", "temperature"]

        // Act
        let order = MeterParameterOrder.parse(stored)

        // Assert
        XCTAssertEqual(order, [
            .memory, .cpu, .swap, .temperature, .loadAverage, .busiestCore,
            .networkIn, .networkOut, .internetIn, .internetOut, .lanIn, .lanOut,
        ])
    }

    func testUnknownNamesAndRepeatsAreDroppedAndTheMissingFollow() {
        // Arrange: a value another build might have written.
        let stored = ["memory", "gpu", "memory", "cpu"]

        // Act
        let order = MeterParameterOrder.parse(stored)

        // Assert: what was stored leads, the rest follow in the default order.
        XCTAssertEqual(Array(order.prefix(4)), [.memory, .cpu, .temperature, .swap])
        XCTAssertEqual(Array(order.dropFirst(4)), Array(MeterParameterOrder.default.dropFirst(4)))
    }

    func testEveryParsedOrderHoldsEachParameterOnce() {
        for stored in [nil, [], ["swap"], ["x", "y"], ["cpu", "cpu", "cpu"]] as [[String]?] {
            let order = MeterParameterOrder.parse(stored)
            XCTAssertEqual(order.count, MeterParameter.allCases.count)
            XCTAssertEqual(Set(order), Set(MeterParameter.allCases))
        }
    }

    func testMovingShiftsOnePlace() {
        let order: [MeterParameter] = [.cpu, .temperature, .memory, .swap]
        XCTAssertEqual(MeterParameterOrder.moving(.memory, by: -1, in: order), [.cpu, .memory, .temperature, .swap])
        XCTAssertEqual(MeterParameterOrder.moving(.cpu, by: 1, in: order), [.temperature, .cpu, .memory, .swap])
    }

    func testMovingStopsAtTheEnds() {
        let order: [MeterParameter] = [.cpu, .temperature, .memory, .swap]
        XCTAssertEqual(MeterParameterOrder.moving(.cpu, by: -1, in: order), order)
        XCTAssertEqual(MeterParameterOrder.moving(.swap, by: 1, in: order), order)
        XCTAssertEqual(MeterParameterOrder.moving(.cpu, by: 99, in: order), [.temperature, .memory, .swap, .cpu])
    }

    func testAssigningSwapsTheChosenFigureWithTheOneInItsPlace() {
        // Arrange
        let order: [MeterParameter] = [.cpu, .temperature, .memory, .lanIn]

        // Act
        let assigned = MeterParameterOrder.assigning(.lanIn, replacing: .temperature, in: order)

        // Assert: the other places keep their figures.
        XCTAssertEqual(assigned, [.cpu, .lanIn, .memory, .temperature])
    }

    func testAssigningTheFigureAlreadyThereChangesNothing() {
        let order: [MeterParameter] = [.cpu, .temperature]
        XCTAssertEqual(MeterParameterOrder.assigning(.cpu, replacing: .cpu, in: order), order)
        XCTAssertEqual(MeterParameterOrder.assigning(.swap, replacing: .cpu, in: order), order)
    }

    func testAssigningPastAHiddenTemperatureLandsInTheDrawnPlace() {
        // Arrange: no sensor, so the drawn order skips the temperature.
        let order: [MeterParameter] = [.temperature, .cpu, .memory, .networkIn]
        let drawn = MeterParameterOrder.drawable(order, temperatureAvailable: false)
        let firstSlot = MeterStyle.ringGauge.slots(order: drawn)[0]

        // Act
        let assigned = MeterParameterOrder.assigning(.networkIn, replacing: firstSlot.parameter, in: order)

        // Assert
        let redrawn = MeterParameterOrder.drawable(assigned, temperatureAvailable: false)
        XCTAssertEqual(MeterStyle.ringGauge.slots(order: redrawn).map(\.parameter), [.networkIn, .memory])
    }

    func testAMacWithNoSensorPassesOverTheTemperature() {
        let order: [MeterParameter] = [.temperature, .cpu, .memory, .swap]
        XCTAssertEqual(MeterParameterOrder.drawable(order, temperatureAvailable: false), [.cpu, .memory, .swap])
        XCTAssertEqual(MeterParameterOrder.drawable(order, temperatureAvailable: true), order)
    }
}

final class MeterSlotTests: XCTestCase {
    private let order: [MeterParameter] = [.memory, .swap, .cpu, .temperature]

    func testOneSlotStylesShowTheFirstParameter() {
        for style in [MeterStyle.birdWithGauge, .flappingBird, .moonPhase, .weather] {
            XCTAssertEqual(style.slots(order: order).map(\.parameter), [.memory], style.rawValue)
        }
    }

    func testTwoSlotStylesShowTheFirstTwo() {
        XCTAssertEqual(MeterStyle.ringGauge.slots(order: order),
                       [MeterSlot(.memory, part: "outer ring"), MeterSlot(.swap, part: "inner ring")])
        XCTAssertEqual(MeterStyle.coffeeCup.slots(order: order),
                       [MeterSlot(.memory, part: "coffee"), MeterSlot(.swap, part: "steam")])
    }

    func testCoreBarsAreTheCPUWhateverTheOrder() {
        XCTAssertEqual(MeterStyle.coreBars.slots(order: order), [MeterSlot(.cpu, part: "bars", isFixed: true)])
    }

    func testTheHeatmapsSideMeterSkipsTheBusiestCoreAndOffersNoCPUFigure() {
        // Arrange
        let order: [MeterParameter] = [.busiestCore, .cpu, .lanOut, .memory]

        // Act
        let slots = MeterStyle.coreHeatmap.slots(order: order)

        // Assert
        XCTAssertEqual(slots, [MeterSlot(.cpu, part: "tiles", isFixed: true), MeterSlot(.lanOut, part: "side meter")])
        XCTAssertEqual(MeterStyle.coreHeatmap.choices(for: slots[0], order: order), [.cpu])
        XCTAssertEqual(MeterStyle.coreHeatmap.choices(for: slots[1], order: order), [.lanOut, .memory])
        XCTAssertEqual(MeterStyle.ringGauge.choices(for: MeterSlot(.cpu, part: "outer ring"), order: order), order)
    }

    func testTheHeatmapsSideMeterIsTheFirstParameterThatIsNotTheCPU() {
        XCTAssertEqual(MeterStyle.coreHeatmap.slots(order: [.cpu, .swap, .memory, .temperature]).map(\.parameter),
                       [.cpu, .swap])
        XCTAssertEqual(MeterStyle.coreHeatmap.slots(order: order).map(\.parameter), [.cpu, .memory])
    }

    func testTheHistoryGraphShowsAsManyAsItHasRows() {
        XCTAssertEqual(MeterStyle.historyGraph.slots(order: order, historyRows: 2).map(\.parameter), [.memory, .swap])
        XCTAssertEqual(MeterStyle.historyGraph.slots(order: order, historyRows: 3).map(\.parameter),
                       [.memory, .swap, .cpu])
        XCTAssertEqual(MeterStyle.historyGraph.slots(order: order, historyRows: 4).map(\.parameter), order)
    }

    func testTheHistoryGraphNamesItsRowsForTheRowsItDraws() {
        // Arrange: no sensor, so three parameters for a graph set to four rows.
        let drawable = MeterParameterOrder.drawable(order, temperatureAvailable: false)

        // Act
        let slots = MeterStyle.historyGraph.slots(order: drawable, historyRows: 4)

        // Assert
        XCTAssertEqual(slots, [
            MeterSlot(.memory, part: "top row"),
            MeterSlot(.swap, part: "middle row"),
            MeterSlot(.cpu, part: "bottom row"),
        ])
    }

    func testWithNoSensorAnOldFourRowGraphNowFillsItsFourthRow() {
        // Arrange: an order stored before the new figures, on a Mac with no
        // sensor, which used to leave a four-row graph with three rows.
        let order = MeterParameterOrder.parse(["cpu", "temperature", "memory", "swap"])
        let drawable = MeterParameterOrder.drawable(order, temperatureAvailable: false)

        // Act
        let slots = MeterStyle.historyGraph.slots(order: drawable, historyRows: 4)

        // Assert: the next figure in the order takes the place, as the
        // temperature's place is taken in every other style.
        XCTAssertEqual(slots.map(\.parameter), [.cpu, .memory, .swap, .loadAverage])
    }

    func testNoStyleShowsAParameterTwice() {
        for style in MeterStyle.allCases {
            for rows in HistoryGraph.rowChoices {
                let parameters = style.slots(order: order, historyRows: rows).map(\.parameter)
                XCTAssertEqual(parameters.count, Set(parameters).count, "\(style.rawValue), \(rows) rows")
                XCTAssertFalse(parameters.isEmpty, style.rawValue)
            }
        }
    }
}

final class SystemReadingsTests: XCTestCase {
    private let readings = SystemReadings(
        cpuPercent: 50,
        temperatureCelsius: 65,
        memory: MemoryUsage(usedBytes: 80, totalBytes: 100),
        swap: SwapUsage(usedBytes: 30, allocatedBytes: 40, physicalMemoryBytes: 100)
    )

    func testEachParameterIsReadOnItsOwnScale() {
        XCTAssertEqual(readings.level(of: .cpu), 5)
        XCTAssertEqual(readings.level(of: .temperature), 5)
        XCTAssertEqual(readings.level(of: .memory), 8)
        // Against the RAM, not against what is allocated: 30 of 40 would be 8.
        XCTAssertEqual(readings.level(of: .swap), 3)
    }

    func testTheNewFiguresAreReadOnTheirScales() {
        // Arrange
        let readings = SystemReadings(
            loadAverage: LoadAverage(one: 4, five: 2, fifteen: 1, cores: 8),
            corePercents: [10, 72, 30],
            network: NetworkRate(receivedPerSecond: 1_000_000, sentPerSecond: 500),
            internet: NetworkRate(receivedPerSecond: 1_000_000_000, sentPerSecond: 0),
            lan: NetworkRate(receivedPerSecond: 31_623, sentPerSecond: 2_000_000_000)
        )

        // Act / Assert: a load of 4 on 8 cores is half full.
        XCTAssertEqual(readings.level(of: .loadAverage), 5)
        XCTAssertEqual(readings.level(of: .busiestCore), 7)
        // 1 MB/s is halfway up the logarithm from 1 KB/s to 1 GB/s.
        XCTAssertEqual(readings.level(of: .networkIn), 5)
        XCTAssertEqual(readings.level(of: .networkOut), 0)
        XCTAssertEqual(readings.level(of: .internetIn), 10)
        XCTAssertEqual(readings.level(of: .internetOut), 0)
        XCTAssertEqual(readings.level(of: .lanIn), 3)
        XCTAssertEqual(readings.level(of: .lanOut), 10)
    }

    func testTheBusiestCoreIsCountedFromOne() {
        XCTAssertEqual(SystemReadings(corePercents: [10, 72, 30]).busiestCore?.core, 2)
        XCTAssertNil(SystemReadings(corePercents: []).busiestCore)
    }

    func testNoReadingIsNilRatherThanZero() {
        let empty = SystemReadings()
        for parameter in MeterParameter.allCases {
            XCTAssertNil(empty.level(of: parameter), parameter.rawValue)
        }
    }

    func testAnythingAboveZeroShowsOneStep() {
        // Arrange
        let slight = SystemReadings(
            cpuPercent: 0.4,
            memory: MemoryUsage(usedBytes: 1, totalBytes: 1_000),
            swap: SwapUsage(usedBytes: 1, allocatedBytes: 1_000, physicalMemoryBytes: 1_000_000)
        )
        let none = SystemReadings(
            cpuPercent: 0,
            swap: SwapUsage(usedBytes: 0, allocatedBytes: 1_000, physicalMemoryBytes: 1_000_000)
        )

        // Act / Assert
        XCTAssertEqual(slight.level(of: .cpu), 1)
        XCTAssertEqual(slight.level(of: .memory), 1)
        XCTAssertEqual(slight.level(of: .swap), 1)
        XCTAssertEqual(none.level(of: .cpu), 0)
        XCTAssertEqual(none.level(of: .swap), 0)
    }
}

final class MeterLevelsTests: XCTestCase {
    private let readings = SystemReadings(
        cpuPercent: 20,
        temperatureCelsius: 100,
        memory: MemoryUsage(usedBytes: 80, totalBytes: 100),
        swap: SwapUsage(usedBytes: 30, allocatedBytes: 40, physicalMemoryBytes: 100)
    )

    private func levels(_ style: MeterStyle, order: [MeterParameter], rows: Int = 4,
                        readings: SystemReadings? = nil, history: LoadHistory = LoadHistory()) -> MeterLevels {
        MeterLevels(style: style, slots: style.slots(order: order, historyRows: rows),
                    readings: readings ?? self.readings, history: history)
    }

    func testTheOrderDecidesWhichLevelIsWhere() {
        XCTAssertEqual(levels(.ringGauge, order: [.cpu, .temperature, .memory, .swap]),
                       MeterLevels(primary: 2, secondary: 10))
        XCTAssertEqual(levels(.ringGauge, order: [.memory, .swap, .cpu, .temperature]),
                       MeterLevels(primary: 8, secondary: 3))
    }

    func testAOneSlotStyleHasNoSecondLevel() {
        XCTAssertEqual(levels(.weather, order: [.swap, .cpu, .memory, .temperature]), MeterLevels(primary: 3))
    }

    func testTheHeatmapCarriesOnlyItsSideMeter() {
        // The tiles come from the cores, so the first level stays out of the
        // picture's key.
        XCTAssertEqual(levels(.coreHeatmap, order: [.cpu, .memory, .swap, .temperature]),
                       MeterLevels(primary: 0, secondary: 8))
        XCTAssertEqual(levels(.coreBars, order: [.memory, .cpu, .swap, .temperature]), MeterLevels())
    }

    func testAMissingReadingDrawsTheFirstSlotEmptyAndTheSecondAbsent() {
        let result = levels(.coffeeCup, order: [.cpu, .temperature, .memory, .swap], readings: SystemReadings())
        XCTAssertEqual(result, MeterLevels(primary: 0, secondary: nil))
    }

    func testTheHistoryGraphHasARowPerSlotInOrder() {
        // Arrange
        var history = LoadHistory()
        history.append(readings)

        // Act
        let result = levels(.historyGraph, order: [.swap, .cpu, .memory, .temperature], rows: 3, history: history)

        // Assert: three rows on the ten-step scale, newest reading last.
        XCTAssertEqual(result.primary, 0)
        XCTAssertNil(result.secondary)
        XCTAssertEqual(result.history.map(\.count), Array(repeating: LoadHistory.capacity, count: 3))
        XCTAssertEqual(result.history.map(\.last), [3, 2, 8])
    }
}

final class ParameterLineTests: XCTestCase {
    private let gigabyte: UInt64 = 1_073_741_824
    private var readings: SystemReadings {
        SystemReadings(
            cpuPercent: 12.34,
            temperatureCelsius: 45.67,
            memory: MemoryUsage(usedBytes: 20 * gigabyte, totalBytes: 24 * gigabyte),
            swap: SwapUsage(usedBytes: 7_200 * 1_048_576, allocatedBytes: 8 * gigabyte, physicalMemoryBytes: 24 * gigabyte)
        )
    }

    func testOneLinePerParameterInTheGivenOrder() {
        // Arrange
        let order: [MeterParameter] = [.memory, .cpu, .swap, .temperature]

        // Act
        let lines = ParameterLine.lines(order: order, slots: [], readings: readings)

        // Assert
        XCTAssertEqual(lines, [
            "Memory 83.3% (20.0 of 24 GB)",
            "CPU 12.3%",
            "Swap 7.0 GB (29% of RAM)",
            "Temperature 45.7 °C",
        ])
    }

    func testAParameterInThePictureNamesItsPart() {
        // Arrange
        let order: [MeterParameter] = [.cpu, .temperature, .memory, .swap]

        // Act
        let lines = ParameterLine.lines(order: order, slots: MeterStyle.ringGauge.slots(order: order), readings: readings)

        // Assert
        XCTAssertEqual(lines[0], "CPU 12.3% — outer ring")
        XCTAssertEqual(lines[1], "Temperature 45.7 °C — inner ring")
        XCTAssertEqual(lines[2], "Memory 83.3% (20.0 of 24 GB)")
    }

    func testAMissingReadingKeepsItsLine() {
        let lines = ParameterLine.lines(order: MeterParameterOrder.default, slots: [], readings: SystemReadings())
        XCTAssertEqual(lines, MeterParameterOrder.default.map { "\($0.displayName) —" })
    }

    func testTheNewFiguresHaveTheirOwnLines() {
        // Arrange
        let readings = SystemReadings(
            loadAverage: LoadAverage(one: 1.5, five: 1.25, fifteen: 1, cores: 8),
            corePercents: [10, 72.04, 30],
            internet: NetworkRate(receivedPerSecond: 2_500_000, sentPerSecond: 800)
        )

        // Act / Assert
        XCTAssertEqual(ParameterLine.text(.loadAverage, readings: readings), "Load Average 1.50, 1.25, 1.00")
        XCTAssertEqual(ParameterLine.text(.busiestCore, readings: readings), "Busiest Core 72.0% (core 2)")
        XCTAssertEqual(ParameterLine.text(.internetIn, readings: readings, part: "gauge"),
                       "Internet In 2.5 MB/s — gauge")
        XCTAssertEqual(ParameterLine.text(.internetOut, readings: readings), "Internet Out 800 B/s")
        XCTAssertEqual(ParameterLine.text(.lanIn, readings: readings), "LAN In —")
    }

    func testSwapUnderAGigabyteIsInMegabytes() {
        let none = SystemReadings(swap: SwapUsage(usedBytes: 0, allocatedBytes: 0, physicalMemoryBytes: 24 * gigabyte))
        XCTAssertEqual(ParameterLine.text(.swap, readings: none), "Swap 0 MB (0% of RAM)")
    }

    func testSpokenFiguresLeaveOutWhatWasNotRead() {
        let spoken = ParameterLine.spoken(
            order: [.memory, .cpu, .swap, .temperature],
            readings: SystemReadings(cpuPercent: 12.3, memory: MemoryUsage(usedBytes: 1, totalBytes: 2))
        )
        XCTAssertEqual(spoken, ["memory 50%", "CPU 12%"])
    }
}
