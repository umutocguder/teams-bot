import Foundation
import CoreGraphics
import ApplicationServices
import IOKit.pwr_mgt

let green = "\u{001B}[32m"
let cyan = "\u{001B}[36m"
let yellow = "\u{001B}[33m"
let red = "\u{001B}[31m"
let reset = "\u{001B}[0m"

let forceActive = CommandLine.arguments.contains("--force")

func currentTimestamp() -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss"
    return formatter.string(from: Date())
}

func isWithinWorkSchedule(date: Date = Date()) -> Bool {
    if forceActive { return true }
    let components = Calendar.current.dateComponents([.weekday, .hour], from: date)
    guard let weekday = components.weekday, let hour = components.hour else {
        return false
    }
    // Calendar.weekday: 1 = Sunday, 2 = Monday ... 6 = Friday, 7 = Saturday
    let isWeekday = (2...6).contains(weekday)
    let isWorkHour = (9..<18).contains(hour)
    return isWeekday && isWorkHour
}

func systemIdleSeconds() -> Double {
    let mouseIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
    let keyIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
    return min(mouseIdle, keyIdle)
}

func nudgeMouseMicro(at currentLocation: CGPoint, source: CGEventSource?) {
    // 1-2 px micro nudge and return so cursor position barely changes
    let offset: CGFloat = Bool.random() ? 1.0 : -1.0
    let target = CGPoint(x: currentLocation.x + offset, y: currentLocation.y)

    if let moveEvent = CGEvent(
        mouseEventSource: source,
        mouseType: .mouseMoved,
        mouseCursorPosition: target,
        mouseButton: .left
    ) {
        moveEvent.post(tap: .cghidEventTap)
    }
    Thread.sleep(forTimeInterval: 0.03)
    if let returnEvent = CGEvent(
        mouseEventSource: source,
        mouseType: .mouseMoved,
        mouseCursorPosition: currentLocation,
        mouseButton: .left
    ) {
        returnEvent.post(tap: .cghidEventTap)
    }
}

func tapHarmlessF16Key(source: CGEventSource?) {
    // F16 (0x6A) is unmapped on macOS (unlike F14/F15 brightness or Fn/Globe emoji)
    let f16Key: CGKeyCode = 0x6A
    if let keyDown = CGEvent(keyboardEventSource: source, virtualKey: f16Key, keyDown: true) {
        keyDown.post(tap: .cghidEventTap)
    }
    Thread.sleep(forTimeInterval: 0.02)
    if let keyUp = CGEvent(keyboardEventSource: source, virtualKey: f16Key, keyDown: false) {
        keyUp.post(tap: .cghidEventTap)
    }
}

var displayAssertion: IOPMAssertionID = 0
var systemAssertion: IOPMAssertionID = 0
var assertionsActive = false

func acquireSleepAssertions() {
    if assertionsActive { return }

    let displayResult = IOPMAssertionCreateWithName(
        kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
        IOPMAssertionLevel(kIOPMAssertionLevelOn),
        "Teams Keep-Alive Display Sleep Prevention" as CFString,
        &displayAssertion
    )

    let systemResult = IOPMAssertionCreateWithName(
        kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
        IOPMAssertionLevel(kIOPMAssertionLevelOn),
        "Teams Keep-Alive System Sleep Prevention" as CFString,
        &systemAssertion
    )

    if displayResult == kIOReturnSuccess && systemResult == kIOReturnSuccess {
        assertionsActive = true
        print("[\(currentTimestamp())] \(green)OK: macOS display and system sleep assertions acquired.\(reset)")
    } else {
        print("[\(currentTimestamp())] \(yellow)Warning: Could not acquire all macOS sleep assertions.\(reset)")
    }
    fflush(stdout)
}

func releaseSleepAssertions() {
    if displayAssertion != 0 {
        IOPMAssertionRelease(displayAssertion)
        displayAssertion = 0
    }
    if systemAssertion != 0 {
        IOPMAssertionRelease(systemAssertion)
        systemAssertion = 0
    }
    if assertionsActive {
        assertionsActive = false
        print("[\(currentTimestamp())] \(yellow)Sleep assertions released; Mac can sleep normally.\(reset)")
        fflush(stdout)
    }
}

func cleanupAndExit() {
    releaseSleepAssertions()
    print("\n\(yellow)Keep-Alive stopped.\(reset)")
    fflush(stdout)
    exit(0)
}

signal(SIGINT) { _ in cleanupAndExit() }
signal(SIGTERM) { _ in cleanupAndExit() }

print("""
\(cyan)=======================================================
Teams & Mac Stealth Keep-Alive v7.3 (1-Min Micro Pulse)
=======================================================\(reset)
Schedule: Weekdays (Mon-Fri) 09:00 - 18:00\(forceActive ? " [FORCED]" : "")
- Accessibility Trusted: \(AXIsProcessTrusted() ? "YES" : "NO")
- Outside schedule: Sleep assertions are released so Mac sleeps normally
- Activity Pulse: 1 px micro mouse nudge + F16 key tap (no brightness change)
- Interval: ~1 minute (55-65 seconds)
Press \(yellow)Ctrl + C\(reset) to stop.
""")
fflush(stdout)

var pulseCount = 0
let hidSource = CGEventSource(stateID: .hidSystemState)
var wasInSchedule: Bool? = nil

while true {
    let inSchedule = isWithinWorkSchedule()

    if !inSchedule {
        if wasInSchedule != false {
            print("[\(currentTimestamp())] \(cyan)Outside work hours (Mon-Fri 09:00-18:00). Idling and allowing system sleep.\(reset)")
            fflush(stdout)
            wasInSchedule = false
        }
        releaseSleepAssertions()
        Thread.sleep(forTimeInterval: 60)
        continue
    }

    if wasInSchedule != true {
        print("[\(currentTimestamp())] \(green)Entering active work window (Mon-Fri 09:00-18:00).\(reset)")
        fflush(stdout)
        wasInSchedule = true
    }

    acquireSleepAssertions()

    if systemIdleSeconds() < 45.0 {
        print("[\(currentTimestamp())] \(cyan)User active recently (idle < 45s) — skipping synthetic pulse.\(reset)")
    } else {
        let currentLocation = CGEvent(source: nil)?.location ?? CGPoint(x: 500, y: 500)
        nudgeMouseMicro(at: currentLocation, source: hidSource)
        tapHarmlessF16Key(source: hidSource)

        pulseCount += 1
        let idle = String(format: "%.1f", systemIdleSeconds())
        print("[\(currentTimestamp())] \(green)Micro pulse #\(pulseCount) (1px + F16) | idle=\(idle)s | AX=\(AXIsProcessTrusted())\(reset)")
    }

    var activityID: IOPMAssertionID = 0
    IOPMAssertionDeclareUserActivity("Teams Micro Keep Alive" as CFString, kIOPMUserActiveLocal, &activityID)
    fflush(stdout)

    let nextInterval = TimeInterval(Int.random(in: 55...65))
    Thread.sleep(forTimeInterval: nextInterval)
}
