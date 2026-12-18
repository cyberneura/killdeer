import XCTest
@testable import KilldeerCore

final class NetworkRateTests: XCTestCase {
    func testTheRateIsTheGrowthOfEachKeyOverTheTime() {
        // Arrange
        let first = ["en0": ByteCounts(received: 1_000, sent: 100), "en1": ByteCounts(received: 0, sent: 0)]
        let second = ["en0": ByteCounts(received: 3_000, sent: 300), "en1": ByteCounts(received: 2_000, sent: 0)]

        // Act
        let rate = NetworkRate.between(first, second, seconds: 2)

        // Assert
        XCTAssertEqual(rate, NetworkRate(receivedPerSecond: 2_000, sentPerSecond: 100))
    }

    func testAKeyThatStartedAgainIsLeftOutRatherThanCancellingTheOthers() {
        // Arrange: en1 was rebuilt and counts from zero again.
        let first = ["en0": ByteCounts(received: 1_000, sent: 0), "en1": ByteCounts(received: 9_000, sent: 0)]
        let second = ["en0": ByteCounts(received: 2_000, sent: 0), "en1": ByteCounts(received: 10, sent: 0)]

        // Act
        let rate = NetworkRate.between(first, second, seconds: 1)

        // Assert
        XCTAssertEqual(rate, NetworkRate(receivedPerSecond: 1_000, sentPerSecond: 0))
    }

    func testADirectionThatWentBackIsDroppedAloneAndTheOtherKept() {
        // Arrange: the route's received counter was reset, its sent one was not.
        let first = ["default -> en0": ByteCounts(received: 9_000, sent: 100)]
        let second = ["default -> en0": ByteCounts(received: 50, sent: 400)]

        // Act
        let rate = NetworkRate.between(first, second, seconds: 1)

        // Assert
        XCTAssertEqual(rate, NetworkRate(receivedPerSecond: 0, sentPerSecond: 300))
    }

    func testAThirtyTwoBitCounterThatCameRoundIsUndone() {
        // Arrange: 1 KiB before the top, 3 KiB after it.
        let first = ["en0": ByteCounts(received: (1 << 32) - 1_024, sent: 0)]
        let second = ["en0": ByteCounts(received: 3_072, sent: 0)]

        // Act
        let wrapped = NetworkRate.between(first, second, seconds: 2, wrapsAt: InterfaceTraffic.wrapsAt)
        let unwrapped = NetworkRate.between(first, second, seconds: 2)

        // Assert: without the width the drop reads as a reset.
        XCTAssertEqual(wrapped, NetworkRate(receivedPerSecond: 2_048, sentPerSecond: 0))
        XCTAssertEqual(unwrapped, NetworkRate(receivedPerSecond: 0, sentPerSecond: 0))
    }

    func testACounterThatDroppedFromLowDownIsAResetNotAWrap() {
        // Arrange: a USB adapter unplugged and plugged back in between two
        // polls, its counter starting again under the same name.
        let first = ["en7": ByteCounts(received: 12 << 20, sent: 0)]
        let second = ["en7": ByteCounts(received: 16 << 10, sent: 0)]

        // Act
        let rate = NetworkRate.between(first, second, seconds: 2, wrapsAt: InterfaceTraffic.wrapsAt)

        // Assert
        XCTAssertEqual(rate, NetworkRate(receivedPerSecond: 0, sentPerSecond: 0))
    }

    func testNothingToCompareIsNoReading() {
        let counts = ["en0": ByteCounts(received: 1, sent: 1)]
        XCTAssertNil(NetworkRate.between([:], counts, seconds: 1))
        XCTAssertNil(NetworkRate.between(["en1": ByteCounts(received: 0, sent: 0)], counts, seconds: 1))
        XCTAssertNil(NetworkRate.between(counts, counts, seconds: 0))
    }

    func testTunnelsLoopbackAndBridgesAreNotCounted() {
        for name in ["en0", "en7", "awdl0", "llw0"] {
            XCTAssertTrue(NetworkInterfaces.countsTraffic(name), name)
        }
        for name in ["lo0", "utun4", "ipsec0", "bridge100", "vmenet0", "gif0", "stf0", ""] {
            XCTAssertFalse(NetworkInterfaces.countsTraffic(name), name)
        }
    }
}

final class RouteTrafficTests: XCTestCase {
    /// As `nettop -m route -L 1 -n -x -J bytes_in,bytes_out` prints it.
    private let output = """
    ,bytes_in,bytes_out,
    ff02::/32 -> en0,0,0,
    default -> utun4 -> fe80::%utun4,500,600,
    fe80::/64 -> en0,692966,484600,
    default -> en0 -> fe80::1%en0,40,50,
    fe80::1%lo0 -> lo0,29659,0,
    default -> en0 -> 192.168.32.1,810304663,29647439,
    192.168.32.1 -> en0,1152,0,
    192.168.32/22 -> en0,504118,54596,
    10/8 -> en0 -> 192.168.32.254,7000,8000,
    127.0.0.1 -> lo0,3909120,3888348,
    127/8 -> lo0 -> 127.0.0.1,7,7,
    """

    func testDefaultRoutesAreTheInternetAndNetworkRoutesTheLAN() throws {
        // Act
        let traffic = try XCTUnwrap(RouteTraffic.parse(nettopCSV: output))

        // Assert: a network reached through a gateway is not the local one,
        // and the tunnel's default, loopback and host routes are left out.
        XCTAssertEqual(traffic.internet, [
            "default -> en0 -> fe80::1%en0": ByteCounts(received: 40, sent: 50),
            "default -> en0 -> 192.168.32.1": ByteCounts(received: 810_304_663, sent: 29_647_439),
            "10/8 -> en0 -> 192.168.32.254": ByteCounts(received: 7_000, sent: 8_000),
        ])
        XCTAssertEqual(traffic.lan, [
            "ff02::/32 -> en0": ByteCounts(received: 0, sent: 0),
            "fe80::/64 -> en0": ByteCounts(received: 692_966, sent: 484_600),
            "192.168.32/22 -> en0": ByteCounts(received: 504_118, sent: 54_596),
        ])
    }

    func testTheColumnsAreFoundByTheirNames() throws {
        // Arrange: the full output, with a time column in front.
        let full = """
        time,,bytes_in,bytes_out,rx_dupe,
        08:58:20.900877,default -> en0 -> 192.168.32.1,700,26,4,
        """

        // Act
        let traffic = try XCTUnwrap(RouteTraffic.parse(nettopCSV: full))

        // Assert
        XCTAssertEqual(traffic.internet["default -> en0 -> 192.168.32.1"], ByteCounts(received: 700, sent: 26))
    }

    func testOutputWithoutTheHeaderIsNotGuessedAt() {
        XCTAssertNil(RouteTraffic.parse(nettopCSV: "default -> en0 -> 192.168.32.1,700,26,\n"))
        XCTAssertNil(RouteTraffic.parse(nettopCSV: ""))
    }
}

final class NetworkMeterTests: XCTestCase {
    func testTheScaleIsLogarithmicFromAKilobyteToAGigabyte() {
        XCTAssertEqual(NetworkMeter.percent(forBytesPerSecond: 999), 0)
        XCTAssertEqual(NetworkMeter.percent(forBytesPerSecond: 1_000_000), 50, accuracy: 0.001)
        XCTAssertEqual(NetworkMeter.percent(forBytesPerSecond: 5_000_000_000), 100)
        XCTAssertEqual(NetworkMeter.percent(forBytesPerSecond: .nan), 0)
    }

    func testRatesAreWrittenInDecimalUnits() {
        XCTAssertEqual(NetworkMeter.format(512), "512 B/s")
        XCTAssertEqual(NetworkMeter.format(12_345), "12.3 KB/s")
        XCTAssertEqual(NetworkMeter.format(1_500_000), "1.5 MB/s")
        XCTAssertEqual(NetworkMeter.format(1_250_000_000), "1.25 GB/s")
        XCTAssertEqual(NetworkMeter.format(-3), "0 B/s")
    }

    func testTheLoadIsMeasuredAgainstTheCores() {
        XCTAssertEqual(LoadAverage(one: 12, five: 0, fifteen: 0, cores: 8).percentOfCores, 150)
        XCTAssertEqual(LoadAverage(one: 3, five: 0, fifteen: 0, cores: 0).percentOfCores, 0)
    }
}

final class HotKeyTests: XCTestCase {
    func testTheDefaultIsCommandOptionShiftK() {
        XCTAssertEqual(HotKey.default.modifierSymbols, "⌥⇧⌘")
        XCTAssertEqual(KeyNames.name(for: HotKey.default.keyCode), "K")
        XCTAssertEqual(HotKey.default.carbonModifiers, 0x0100 | 0x0200 | 0x0800)
        XCTAssertTrue(HotKey.default.isUsable)
    }

    func testShiftAloneOrAnUnnamedKeyCannotBeRegistered() {
        XCTAssertFalse(HotKey(keyCode: 0x28, modifiers: [.shift]).isUsable)
        XCTAssertFalse(HotKey(keyCode: 0x28, modifiers: []).isUsable)
        // Escape cancels choosing a key, so it cannot end a shortcut.
        XCTAssertFalse(HotKey(keyCode: 0x35, modifiers: [.command]).isUsable)
        XCTAssertTrue(HotKey(keyCode: 0x7A, modifiers: [.control]).isUsable)
    }

    func testAStoredShortcutComesBackAsItWasAndRubbishDoesNot() {
        // Arrange
        let key = HotKey(keyCode: 0x31, modifiers: [.control, .option])

        // Act
        let restored = HotKey(stored: key.stored)

        // Assert
        XCTAssertEqual(restored, key)
        XCTAssertNil(HotKey(stored: nil))
        XCTAssertNil(HotKey(stored: ["keyCode": -1, "modifiers": 1]))
        XCTAssertNil(HotKey(stored: ["keyCode": "K"]))
        // Bits with no modifier behind them would be saved but never registered.
        XCTAssertEqual(HotKey(stored: ["keyCode": 40, "modifiers": 31])?.modifiers, .all)
    }

    func testOnlyKnownGraphNamesAreHidden() {
        XCTAssertEqual(DashboardGraph.parseHidden(["lan", "gpu", "cores"]), [.lan, .cores])
        XCTAssertEqual(DashboardGraph.parseHidden(nil), [])
    }
}
