# B-3: CommandProtocol (CommandSession)

File: `Packages/MAVLinkKit/Sources/MAVLinkKit/CommandProtocol.swift`.
(The `MAVLinkSender.pack(any:)` extension in this file is specified in [MAVLinkFraming.md](MAVLinkFraming.md) §2.6.)

Public sources: mavlink.io "Command Protocol" (COMMAND_LONG, COMMAND_ACK with MAV_RESULT, `confirmation` incremented on
every resend, MAV_RESULT_IN_PROGRESS with `progress`), `common.xml` (MAV_CMD_COMPONENT_ARM_DISARM 400 with param2
21196 = force, MAV_CMD_DO_SET_MODE 176 with param1 = MAV_MODE_FLAG_CUSTOM_MODE_ENABLED and param2 = custom mode,
MAV_CMD_PREFLIGHT_REBOOT_SHUTDOWN 246 with param1 1 = reboot autopilot), ArduPilot docs "MAVLink commands"
(ArduPilot uses DO_SET_MODE with the custom mode in param2). COMMAND_ACK carries no request id, so ACKs for two
in-flight commands with the same id cannot be told apart; the design below exists because of that (BUG-002).

## 1. Public interface

```
public final class CommandSession {                                   // App (CommandCenter), harness, tests
    public struct Config {
        public var timeout: TimeInterval   // 1.5
        public var attempts: Int           // 3
        public init()
        public static var narrowLink: Config { get }    // timeout 3, attempts 4
    }
    public enum Event: Equatable {
        case accepted(command: UInt16)
        case inProgress(command: UInt16, progress: UInt8)
        case rejected(command: UInt16, result: UInt8)
        case timedOut(command: UInt16)
    }
    public let targetSystem: UInt8
    public let targetComponent: UInt8
    public var config: Config
    public static let supersedable: Set<UInt16>                       // [400, 176]; internal-only use today
    public init(targetSystem: UInt8, targetComponent: UInt8 = 1, config: Config = Config())
    public var pendingCommands: [UInt16] { get }
    public func inFlight(_ command: UInt16) -> MAV.CommandLong?
    public func ambiguityRemaining(_ command: UInt16, now: TimeInterval) -> TimeInterval
    public func queuedCount(_ command: UInt16) -> Int
    public func send(_ command: UInt16, params p: [Float] = [], now: TimeInterval) -> [MAVLinkMessage]
    public func confirmByState(_ command: UInt16, now: TimeInterval) -> [Event]
    public func arm(_ arm: Bool, force: Bool = false, now: TimeInterval) -> [MAVLinkMessage]
    public func setMode(_ customMode: UInt32, now: TimeInterval) -> [MAVLinkMessage]
    public func reboot(now: TimeInterval) -> [MAVLinkMessage]
    public func handle(_ ack: MAV.CommandAck, now: TimeInterval) -> [Event]
    public func tick(now: TimeInterval) -> (messages: [MAVLinkMessage], events: [Event])
    public static func resultText(_ result: UInt8) -> String
}
```

## 2. Behaviour (pure state machine; caller supplies `now`, sends what is returned, feeds COMMAND_ACKs in)

### 2.1 State
Per command id at most **one in-flight command**, holding: the COMMAND_LONG, the number of times sent (`attempts`), the
time of the last send, and an *ambiguity deadline* (−∞ unless set by a supersede). Per command id a **FIFO queue** of
COMMAND_LONGs not yet sent. Commands with different ids are fully independent.

- `pendingCommands`: the ids that have an in-flight command or a non-empty queue, unique, sorted ascending.
- `inFlight(id)`: the in-flight message, or nil.
- `ambiguityRemaining(id, now)`: max(0, deadline − now) for the in-flight command; 0 if none.
- `queuedCount(id)`: number of queued (unsent) commands for the id.

### 2.2 `send(id, params, now)`
Builds COMMAND_LONG: param1…param7 from `params` (missing ones 0, extras beyond 7 ignored), `command` = id, target
system/component of the session, `confirmation` 0.
- No in-flight command for the id → it becomes in flight (attempts 1, sent now, no ambiguity); return `[msg]`.
- An in-flight command exists and the id is **supersedable** (400 arm/disarm, 176 set mode): the new command replaces
  the in-flight one **at once** (attempts 1, sent now, ambiguity deadline = now + `config.timeout`); the old one is
  never resent; return `[msg]`. Reason (BUG-002, review 1): the pilot changed their mind (ARM then DISARM, LOITER then
  RTL); a late ARM retry could re-arm after a DISARM, and an emergency (force) disarm must never wait in a queue.
- Otherwise (e.g. servo, relay, motor test, message interval, where param1 selects *what* is addressed): append to the
  id's queue and return `[]`. Every queued command is sent later, in order, none dropped (BUG-002 review 1: three quick
  servo taps 5, 6, 7 must all go out).

### 2.3 `handle(COMMAND_ACK, now)`
Matches by `ack.command` only (target fields are not checked).
1. No in-flight command for that id → `[]`.
2. In-flight command was released from the queue but not sent yet (attempts 0) → `[]` (the ACK can only be a duplicate
   for the previous command; review 4).
3. `now` < ambiguity deadline → `[]` (it may answer the superseded command; a later ACK after our resend, or the vehicle
   state, decides).
4. result 0 ACCEPTED → remove the in-flight command, release the queue (§2.5), return `[.accepted(id)]`.
5. result 5 IN_PROGRESS → keep it in flight, set its last-send time to `now` (wait, don't resend), return
   `[.inProgress(id, progress: ack.progress)]`.
6. any other result → remove, release the queue, return `[.rejected(id, result:)]`.

### 2.4 `confirmByState(id, now)` (BUG-002)
The app calls it when the vehicle's HEARTBEAT shows that an in-flight arm/disarm or mode change took effect (armed flag
or custom mode), which matters when its ACK is lost or ambiguous. If an in-flight command exists, has been sent at least
once, and `now` ≥ its ambiguity deadline → remove it, release the queue, return `[.accepted(id)]`. Otherwise `[]`
(inside the window a heartbeat from before the superseded command took effect could confirm a lost DISARM; review 2).

### 2.5 Releasing the queue
When an in-flight command is resolved (accepted, rejected, confirmed by state, or timed out) and the id's queue is not
empty, the first queued command becomes in flight **unsent**: attempts 0, last-send time −∞, no ambiguity. It goes out
on the next `tick` (not in the same call that resolved the previous one) and is then retried on its own.

### 2.6 `tick(now)`
For every in-flight command (iterate over the state as it was at the start of the tick) with `now − lastSent ≥
config.timeout`:
- attempts ≥ `config.attempts` → remove it, emit `.timedOut(id)`, release the queue (the released one goes out on the
  following tick);
- else attempts += 1, lastSent = now, `confirmation` = min(255, attempts − 1), resend it. A released command's first
  send therefore has confirmation 0, its first resend 1, and so on.
No ambiguity window is set on resends or on released commands (review 3/5: it made every later queued command go out
twice). Known limit: a duplicate ACK of the previous command arriving after the released one was sent resolves the
released one.
Defaults: a command is sent 3 times 1.5 s apart and times out 4.5 s after the first send (`.narrowLink`: 4 × 3 s).
Order of messages/events among several ids is unspecified.

### 2.7 Builders
- `arm(arm, force:, now:)` = `send(400, [arm ? 1 : 0, force ? 21196 : 0])`.
- `setMode(customMode, now:)` = `send(176, [1, Float(customMode)])`.
- `reboot(now:)` = `send(246, [1])`.

### 2.8 `resultText(result)` (shown in the app's banners; exact)
0 "Accepted", 1 "Temporarily rejected", 2 "Denied", 3 "Unsupported", 4 "Failed", 5 "In progress", 6 "Cancelled",
anything else "Result <n>".

## 3. Tests that pin it

- Unit: `CommandTests.testArmRetriesWithIncrementingConfirmationThenAck` (confirmation 0 then 1 at t = 1.6),
  `testRejectedAndTimedOut` (DENIED → `.rejected(176, 2)`; reboot with no ACK → exactly one `.timedOut(246)` by t = 20),
  `testSetModeParams` (176, param1 1, param2 16); `BreakTestRegressionTests.test_BUG002_disarmNotCompletedByEarlierArmAck`,
  `test_BUG002_secondModeChangeRetriedAfterFirstAck`, `test_BUG002_disarmSentAtOnceAndArmNotResent`,
  `test_BUG002_forceDisarmNotAcceptedByArmAck` (window 1.5 s: confirmByState empty at 0.5, accepted at 2.5),
  `test_BUG002_servoTapsAreNotDropped`, `test_BUG002_duplicateAckDoesNotAcceptUnsentQueuedCommand`,
  `test_BUG002_queueRecoversAfterLostAckAndTimeout`, `test_BUG002_forceDisarmGoesOutImmediately`.
- Harness: `arm_disarm`, `reject_arm`, `no_ack`, `mode_change`, `mode_change_mid_mission`, `guided_takeoff`, `reboot`,
  `prearm_check`, `motor_test`, `servo_before_params`, `accel_cal`, `accel_cal_lossy`, `accel_cal_lossy_retap`,
  `compass_cal`, `disconnect_on_arm`, `probe:command_overwrite`, `lossy_link`.
- SITL: `sitl_arm`, `sitl_mode_change`, `sitl_reboot`, `sitl_prearm_check`, `sitl_auto`, `sitl_accel_probe`.
- Catalyst UI: `test_D1_prearmButton`, `test_D6_motorTestLockouts`, `test_F4_servoMotorOutputsGreyed`,
  `test_BUG013_disconnectWhileArmedAsksFirst`.
