/// Publishes an output's stored profile to the audio daemons.
public protocol Publishing: AnyObject {
    /// Never blocks the caller: the publish runs on a background queue.
    /// `completion` runs on the main queue with the result.
    func publish(for output: OutputInfo, completion: @escaping (Bool) -> Void)
}
