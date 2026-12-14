/// Asks for the current output's stored profile to be published to the audio daemons.
public protocol Publishing: AnyObject {
    /// Never blocks the caller. The publish reads the route and the store when
    /// it runs, is coalesced with requests still waiting (whose completions are
    /// dropped) and skips call routes. `completion` runs on the main queue.
    func publishCurrentOutput(completion: @escaping (Bool) -> Void)
}
