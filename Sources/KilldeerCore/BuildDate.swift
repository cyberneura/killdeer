import Darwin
import Foundation

public enum BuildDate {
    /// The build time in the viewing Mac's time zone, using the zone name at
    /// that instant so builds from either side of a DST change are labelled correctly.
    public static func localText(epochSeconds: Int) -> String? {
        var epoch = time_t(epochSeconds)
        var local = tm()
        guard localtime_r(&epoch, &local) != nil, let zone = local.tm_zone else { return nil }
        return line(local, zone: String(cString: zone))
    }

    static func line(_ local: tm, zone: String) -> String {
        String(format: "(%04d-%02d-%02d %02d:%02d %@)",
               local.tm_year + 1900, local.tm_mon + 1, local.tm_mday,
               local.tm_hour, local.tm_min, zone)
    }
}
