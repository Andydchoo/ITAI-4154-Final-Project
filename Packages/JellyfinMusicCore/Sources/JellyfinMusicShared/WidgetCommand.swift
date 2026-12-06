/// A widget's playback button. The app's `AudioPlaybackIntent`s run it in the app's process;
/// the widget extension only names it.
public enum WidgetCommand: Sendable {
    case togglePlayPause, next, previous
}
