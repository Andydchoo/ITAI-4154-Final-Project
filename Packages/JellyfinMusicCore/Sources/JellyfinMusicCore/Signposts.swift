import os

/// Points of Interest for Instruments: intervals and events around launch, playback start,
/// favorites, playlist reads and Home, so a Time Profiler or Hangs recording shows which of
/// them a hang falls into. Close to free while nothing records. Static names only: never a
/// URL, a server name or anything the user typed.
public enum Signposts {
    public static let poi = OSSignposter(subsystem: "com.AC.FinMusic", category: .pointsOfInterest)
}
