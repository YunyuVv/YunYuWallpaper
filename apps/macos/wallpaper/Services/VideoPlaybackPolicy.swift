import Foundation

// VideoPlaybackPolicy：分别记录手动、系统和节能暂停原因，避免单个唤醒事件覆盖其他暂停条件。
struct VideoPlaybackPolicy {
    var manual = false
    var systemAsleep = false
    var displaysAsleep = false
    var inactiveSession = false
    var lowPower = false
    var automaticPause = true
    var conserveResources = true

    // Decision：可见的暂停画面需要保留静帧，只有不可见的暂停画面才允许释放播放条目。
    struct Decision: Equatable {
        let play: Bool
        let unloadWhenIdle: Bool
    }

    // decision：每个窗口独立计算，系统休眠和用户会话切换不受节能开关影响。
    func decision(visible: Bool) -> Decision {
        let suspended = systemAsleep || displaysAsleep || inactiveSession
        let paused = manual || suspended || (automaticPause && (lowPower || !visible))
        return Decision(play: !paused, unloadWhenIdle: conserveResources && paused && (suspended || !visible))
    }
}
