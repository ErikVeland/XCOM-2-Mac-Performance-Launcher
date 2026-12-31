#!/usr/bin/env python3
"""Focused synthetic parser fixture. No game execution or project build."""
from pathlib import Path
import subprocess,tempfile
path=Path(__file__).resolve().parent.parent
s=(path/"Engine.swift").read_text()
start=s.index("struct BenchmarkTelemetryEvent {")
end=s.index("struct AutomaticPairResult {",start)
prefix="""import Foundation
func file(_ u:URL)throws{}
func fail(_ s:String)throws -> Never{throw NSError(domain:s,code:1)}
"""
program=r'''
func transcript(_ names:[String])->BenchmarkTelemetrySnapshot{
    BenchmarkTelemetrySnapshot.parse(names.enumerated().map {"\($0.offset)\t\($0.offset*1_000_000_000)\t\($0.element)\n"}.joined())
}
let validNames=["telemetry_start","manual_native_tables_verified_v1","engine_running_flag","manual_slot_proven_at_load","manual_original_delegate_exact","manual_native_load_call","manual_native_load_return","manual_read_identity_exact","manual_native_read_call","manual_original_ui_callback_success","manual_native_read_return","tactical_finish_load_return","manual_tactical_hud_init","telemetry_shutdown"]
let baseline=transcript(validNames)
precondition(baseline.valid && baseline.manualNativeLoadToHUDSeconds==7)
precondition(!baseline.qualifiedSequence, "Manual evidence must never qualify an autonomous run")
let lazy=transcript(["telemetry_start","manual_native_tables_verified_v1","manual_common_missing","manual_b18_common_gate_fail","manual_save_array_empty","manual_probe_end","telemetry_shutdown"])
precondition(lazy.valid && lazy.manualNativeLoadToHUDSeconds==nil)
for missing in ["manual_slot_proven_at_load","manual_original_delegate_exact","manual_read_identity_exact","manual_original_ui_callback_success","tactical_finish_load_return","manual_tactical_hud_init","telemetry_shutdown"] {
    precondition(transcript(validNames.filter{$0 != missing}).manualNativeLoadToHUDSeconds==nil,missing)
}
for mismatch in ["manual_native_slot_name_mismatch","manual_read_off_game_thread","manual_engine_receiver_mismatch","manual_original_ui_callback_unproven"] {
    var names=validNames; names.insert(mismatch,at:6)
    precondition(transcript(names).manualNativeLoadToHUDSeconds==nil,mismatch)
}
var duplicate=validNames;duplicate.insert("manual_native_load_call",at:6)
precondition(transcript(duplicate).manualNativeLoadToHUDSeconds==nil)
precondition(!transcript(["telemetry_start","manual_native_tables_verified_v1","manual_unknown_untrusted_label"]).valid)
print("PASS 16 synthetic manual diagnostic parser gates; exact native interval only and never an autonomous benchmark")
'''
with tempfile.TemporaryDirectory(prefix="x2-manual-receipt-") as tmp:
    fixture=Path(tmp)/"fixture.swift";fixture.write_text(prefix+s[start:end]+program)
    compiler="/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
    subprocess.run([compiler,"-frontend","-interpret","-target","arm64-apple-macosx14.0","-sdk","/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk","-module-cache-path",str(Path(tmp)/"cache"),str(fixture)],check=True)
