# B-2: Generated MAVLink message code and its generator

Replaces: `Packages/MAVLinkKit/Sources/MAVLinkKit/Generated/MAVLinkMessages.swift` (16,965 lines, 349 messages),
`tools/gen_swift.py`, `tools/mavlink_defs.json`, `tools/dump_mavlink_defs.ps1`, `tools/make_fixtures.ps1`,
`Packages/MAVLinkKit/Tests/MAVLinkKitTests/Fixtures/mp_packets.json`, and `tools/mavlink_ref.py` (a Python twin of
the dirty codec; delete it or rewrite it from B-1's spec).

Today's table was read by reflection out of Mission Planner's `MAVLink.dll` (LIC-10). The new chain is:
**upstream MAVLink XML (pinned commit) → own generator (Python 3 stdlib, in `tools/`) → generated Swift**, plus
**own fixture generator → pymavlink as oracle → new fixture JSON**.

## 1. Public interface the generated file must provide

All *App* unless marked. The harness compiles App sources with a plain `import MAVLinkKit`, so these must be `public`.

```
public enum MAV {}                                             // namespace, App
public enum MAVLinkMessages {                                  // App (harness Fuzz), tests
    public static func info(for id: UInt32) -> MAVMessageInfo?
    public static func decode(id: UInt32, payload: [UInt8]) -> MAVLinkMessage?
}
extension MAV {
    public struct <TypeName>: MAVLinkMessage, Equatable {      // one per message
        public static let mavInfo: MAVMessageInfo              // = MAVMessageInfo(id:name:crcExtra:minLength:length:)
        public var <field>: <SwiftType>                        // one per XML field, wire order
        public init(<field>: <SwiftType> = 0, ...)             // memberwise, wire order, all defaulted
        public init(payload p: MAVLinkPayloadReader)
        public func encode(into w: inout MAVLinkPayloadWriter)
    }
}
```

`MAVMessageInfo`, `MAVLinkMessage`, `MAVLinkPayloadReader`, `MAVLinkPayloadWriter` are defined in B-1
([MAVLinkPayload.md](MAVLinkPayload.md)).

### 1.1 Message types the app, harness and tests use (must exist with these names)

Used by App/harness: `CommandLong, CommandAck, Statustext, ParamValue, Heartbeat, RadioStatus, VfrHud, SysStatus,
MagCalReport, LogEntry, LogData, GlobalPositionInt, Attitude, Vibration, SetPositionTargetGlobalInt, ServoOutputRaw,
ScaledPressure2, RcChannels, NavControllerOutput, MissionItemReached, MissionCurrent, MissionAck, ManualControl,
MagCalProgress, HomePosition, GpsRawInt, EscTelemetry5To8, EscTelemetry1To4, EkfStatusReport, BatteryStatus,
AdsbVehicle, RequestDataStream, ParamSet, MissionRequestInt, MissionRequest, MissionItemInt, MissionItem,
MissionCount, LogErase`.
Used by other MAVLinkKit files: `ParamRequestList, ParamRequestRead, LogRequestList, LogRequestData, LogRequestEnd,
MissionRequestList, MissionClearAll, MissionSetCurrent`.
Field names follow §3.3; examples the app relies on: `AdsbVehicle.ICAOAddress`, `Statustext.text: [UInt8]`,
`ParamValue.paramId: [UInt8]`, `CommandLong.param1…param7, command, targetSystem, targetComponent, confirmation`,
`ServoOutputRaw.port`, `BatteryStatus.id`, `AdsbVehicle.lat/lon/callsign`, `MissionAck.type/missionType`.

Every other message of the XML set is generated the same way; nothing else names them, except the harness fuzzer
(`testing/harness/Sources/Fuzz.swift`), which iterates every ID for which `info(for:)` is non-nil.

## 2. Input: XML and pinned commit

- **Repository:** `https://github.com/ArduPilot/mavlink` (ArduPilot's MAVLink tree, the one the vehicle firmware is
  built from). **Commit:** `288b907c384a892c8519bfe271682424b1e1a3a0` (the `modules/mavlink` submodule of the
  `Copter-4.7.3` tag, i.e. exactly what ArduCopter 4.7.3 speaks; available locally in
  `testing/.sitl/ardupilot/modules/mavlink`). Record the commit in the generated file header.
- **Root file:** `message_definitions/v1.0/all.xml`, following `<include>` recursively (each file once). At that
  commit this loads: `all, ardupilotmega, ASLUAV, common, development, icarous, minimal, python_array_test, standard,
  test, ualberta, uAvionix, loweheiser, storm32, AVSSUAS, cubepilot, csAirLink` (`matrixpilot` and `paparazzi` are
  commented out upstream because of ID clashes).
- Result: **350 messages, 194 of them with ID < 256**, maximum payload 255 bytes.
- Licence note for the record: the XML ships in a repo whose `COPYING` puts the generator (incl. pymavlink) under
  LGPLv3 with an MIT exception for generated output; the audit treats the XML/generated code as MIT. pymavlink is
  used only as an external test oracle under `testing/`, never copied or shipped. Lawyer to confirm (LIC-10).

### 2.1 Planned differences from today's table (accepted, all additive or unused)

Compared on 2026-12-02 (spec side) between today's table and the pinned XML: 345 messages are identical (ID, name,
CRC_EXTRA, min length, length, field names, wire offsets, array lengths). The rest:

| Change | Messages | Effect |
|---|---|---|
| New message | `PARAM_ERROR` (345), `ORBIT_EXECUTION_STATUS` (360) | additive |
| Dropped | `zVIDEO_STREAM_INFORMATION` (26900) | exists only in Mission Planner, not in any upstream XML; not referenced by app/tests |
| New extension fields | `SYS_STATUS` (+`onboard_control_sensors_{present,enabled,health}_extended`, length 31 → 43), `FLIGHT_INFORMATION` (+`landing_time`, 28 → 32), `GIMBAL_DEVICE_INFORMATION` (+`cap_flags2`, 145 → 149) | new defaulted init parameters at the end and new stored properties: source-compatible; CRC_EXTRA unchanged (extensions don't enter it) |

Any other difference found by the cross-check (§6) is a generator bug.

## 3. Generator contract (derivations per mavlink.io)

Public sources: mavlink.io "Serialization" (field reordering, CRC_EXTRA, MAVLink 2 extensions, empty-byte payload
truncation), "Message Definitions (XML)" (types, arrays, extensions), "MAVLink 2" (incompat flags).

### 3.1 Per message
- `id` = XML `id`; `name` = XML `name` verbatim (upper snake case).
- **Field types:** `uint8_t`/`uint8_t_mavlink_version` → `UInt8`; `int8_t` → `Int8`; `uint16_t` → `UInt16`;
  `int16_t` → `Int16`; `uint32_t` → `UInt32`; `int32_t` → `Int32`; `uint64_t` → `UInt64`; `int64_t` → `Int64`;
  `float` → `Float`; `double` → `Double`; `char` → `UInt8` (a single `char` is a plain `UInt8`).
  `type[N]` → Swift array `[T]` of the element type above, with fixed wire length N; `char[N]` → `[UInt8]`
  (text is handled by `MAVString`, see B-1). Enum and bitmask attributes do not change the Swift type.
- **Wire order:** non-extension fields stably sorted by element size, largest first (8, 4, 2, 1 bytes; an array sorts
  by its element size); then the extension fields (those after `<extensions/>`) in XML order, unsorted.
- **Offsets:** consecutive, no padding, little-endian. `minLength` = total size of non-extension fields;
  `length` = total size of all fields.
- **CRC_EXTRA:** X.25 CRC (B-1) seeded 0xFFFF over the ASCII text: message name + space, then for each
  **non-extension** field in wire order: base type name (`uint8_t` for `uint8_t_mavlink_version`) + space, field
  name + space, and, for arrays, one byte holding the array length. Result byte = low byte XOR high byte of the CRC.
  Known values the tests pin: HEARTBEAT 50, ATTITUDE 39, PARAM_VALUE 220; STATUSTEXT `length` 54.

### 3.2 Swift type names
Split the XML message name on `_`, drop empty pieces, and for each piece uppercase its first character and lowercase
the rest; concatenate. Examples: `HEARTBEAT` → `Heartbeat`, `ESC_TELEMETRY_1_TO_4` → `EscTelemetry1To4`,
`SCALED_PRESSURE2` → `ScaledPressure2`, `GPS_RAW_INT` → `GpsRawInt`. The generator must assert the names are unique.

### 3.3 Swift property names (pinned by `FixtureTests.camel` and by the app)
Split the XML field name on `_`, drop empty pieces; keep the **first piece exactly as written** (case preserved);
for every later piece uppercase only its first character and keep the rest as written; concatenate.
Examples: `custom_mode` → `customMode`, `ICAO_address` → `ICAOAddress`, `param_id` → `paramId`,
`hRef_t` → `hRefT`, `EAS2TAS` → `EAS2TAS`. If the result is a Swift keyword (list: `associatedtype class deinit enum
extension fileprivate func import init inout internal let open operator private protocol public rethrows static struct
subscript typealias var break case continue default defer do else fallthrough for guard if in repeat return switch
where while as catch false is nil super self Self throw throws true try Type Protocol any some`), declare and label it
with backticks. No field in the pinned XML needs this today.

### 3.4 Shape of each struct (exact, the tests and the app rely on it)
- Conforms to `MAVLinkMessage, Equatable` and nothing else. Synthesized `Equatable`.
- `public static let mavInfo` with the five values of §3.1.
- **Stored properties: exactly one per XML field, declared in wire order, nothing else stored.** `FixtureTests` counts
  `Mirror` children and the app's message inspector (`App/UI/InspectorView.swift`) lists them in declaration order.
  Mark extension fields with a trailing `// extension field` comment (cosmetic).
- Memberwise `public init` with one labelled parameter per field **in wire order** (call sites in the app pass labels
  in that order, e.g. `MAV.CommandLong(param1:…param7:command:targetSystem:targetComponent:confirmation:)`,
  `MAV.ParamSet(paramValue:targetSystem:targetComponent:paramId:paramType:)`). Every parameter has a default: `0` for
  scalars, an array of N zeros for arrays.
- `init(payload:)`: reads each field at its offset with the reader's typed accessor; arrays read all N elements.
  The reader is already zero-extended to `length` (B-1), so short MAVLink 2 payloads decode with zero tails.
- `encode(into:)`: writes each field at its offset; for an array writes `min(N, array.count)` elements (a shorter
  array leaves zeros, a longer one is cut). Payload length is the writer's (= `length`).

### 3.5 Lookup tables
- `info(for:)` returns the struct's `mavInfo` for every generated ID, `nil` otherwise (e.g. `0xFFFFFF`).
- `decode(id:payload:)` returns the decoded struct (as `MAVLinkMessage`) for every generated ID, the reader built with
  that message's full `length`; `nil` for unknown IDs. Must not trap for any payload length (0…255).
- Messages are emitted sorted by ID. File header: "GENERATED FILE - do not edit", the regeneration command, the XML
  repo + commit, the message count, `// swiftlint:disable all`.

## 4. Generator tool requirements
- `python3 -I tools/<new_generator>.py [--xml-dir DIR]`, standard library only (`xml.etree`), reads the XML directly
  (no intermediate JSON from any GCS). Deterministic output (same input → byte-identical file, `\n` line endings).
- Fails loudly on: duplicate message IDs, duplicate Swift type names, unknown field types, payload > 255 bytes.
- Optional: `--dump-json` writes the parsed table (id, name, crc_extra, min/len, ordered fields with offsets) for the
  cross-check.

## 5. Fixtures and `FixtureTests` (the one planned test change)
New fixture generator (own code, Python, run in `testing/.venv` or with `PYTHONPATH` pointing at the pinned
`modules/mavlink` tree for pymavlink):
- For every message in the XML set, two variants: **variant 0** all fields random; **variant 1** only the first
  wire-order field random, the rest zero (exercises MAVLink 2 trailing-zero truncation).
- Random values: integers uniform over the type's range; floats/doubles exactly representable (k/8 for integer k in
  −80000…80000) so text round-trips are lossless; `char[N]` filled as bytes.
- sysid = 1 + (k mod 250), compid = 1 + (7k mod 250), seq = k mod 256, with k the fixture index.
- Encode with **pymavlink** (`MAVLink(…)`, `srcSystem/srcComponent`, `seq`): `v2` always; `v1` (`force_mavlink1=True`)
  only for IDs < 256. pymavlink's MAVLink 1 packing keeps the full payload including extension fields (no truncation),
  which is the behaviour B-1 requires (`encodeV1`).
- JSON schema (same as today, file renamed e.g. `Fixtures/mavlink_packets.json`): array of objects
  `{id, name, variant, sysid, compid, seq, v2: "HEX", v1: "HEX" (optional), fields: {xml_field_name: "value" |
  ["v", …]}}`; integers in decimal, floats in shortest round-trip text, `char[N]` as a list of byte values.
- `FixtureTests` changes only in: the resource name, the comment (no Mission Planner wording), the test name
  (`…IdenticallyToReferenceEncoder`), and the counts: `fixtures.count == 700` and `checked == 1088`
  (700 v2 + 2 × 194 v1). The test logic (parse → compare header fields and raw bytes → decode → compare every field by
  `camel(name)` via `Mirror` → property count → re-encode byte-identical → noisy/chunked stream test) stays.

## 6. Cross-checks to run before accepting
1. Table check: for every message, the generated `mavInfo` (id, name, crcExtra, minLength, length) and the field
   list (camel name, Swift type, offset, array length) equal pymavlink's parse of the same XML (`mavparse`:
   `crc_extra`, `wire_min_length`, `wire_length`, `ordered_fields[].wire_offset/array_length`).
2. The new `FixtureTests` pass (byte-identical re-encoding of pymavlink frames, v1 and v2, with truncated payloads).
3. Diff report against today's table equals §2.1 exactly.
4. All B-1/B-3 unit tests, harness `all` + `probes` (incl. `probe:fuzz_pipeline`, which feeds random payloads for every
   ID through the app's handlers) and SITL `sitl` pass.

## 7. Tests that pin it
- Unit: `FixtureTests` (all three tests; replaced per §5), `CoreTests.testKnownTableEntriesMatchMissionPlanner`
  (CRC_EXTRA 50/39/220, STATUSTEXT length 54, unknown ID nil; rename the test, values stay),
  `CoreTests.testV2TruncatedPayloadIsZeroExtended`, `testStringHelpers`, `testSignedPacketIsFramedAndSignatureSkipped`,
  and every protocol test (they build and decode the structs).
- Harness: every scenario (all traffic goes through these structs); `probe:fuzz_pipeline`,
  `probe:fuzz_pipeline_skip_known`, `malformed`, `high_rate`, `esc_telemetry`, `nc_setpoint_messages`.
- SITL: `sitl_smoke` and all `sitl_*` (real ArduCopter 4.7.3 speaks this exact XML).
