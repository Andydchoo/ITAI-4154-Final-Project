/// The notes under Settings sections that the user shortened in Phase 27: one line each at
/// the standard text size (`FinMusicTests` measures them).
enum SettingsText {
    static let libraryFooter = "Updates when FinMusic opens or you refresh."
    static let appearanceFooter = "Reduce Motion stops moving backgrounds."
    static let playbackFooter = "Evens out loudness; songs are only turned down."
    /// The wording of Phase 38's plan (user-approved); two lines at the standard text size, so it is
    /// not among the notes `FinMusicTests` measures against one line.
    static let autoplayFooter = "When your queue ends, similar songs from your library keep playing."
    /// Shown with the LRCLIB switch: what the opt-in lookup sends and to whom. It is the
    /// app's disclosure for that data (docs/research/PUBLIC_RELEASE.md, G15); keep both parts.
    static let lyricsProviderFooter = "Asks lrclib.net, sending only song details."
}
