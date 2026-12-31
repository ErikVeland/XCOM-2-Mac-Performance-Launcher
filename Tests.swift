import Foundation
func selfTest()throws {
    func expect(_ condition:Bool,_ label:String)throws{if !condition{try fail("FAIL: "+label)};print("PASS: "+label)}
    var fixture=Data([1,2,3,4])
    try checkedReplace(&fixture,1,[2,3],[5,6])
    try expect(fixture==Data([1,5,6,4]),"exact replacement")
    do {try checkedReplace(&fixture,1,[2,3],[0,0]);try fail("unexpected replacement")} catch Failure.message(let s){try expect(s.contains("mismatch"),"reject original-byte mismatch")}
    do {_=try patchExecutable(Data([0xcf,0xfa,0xed,0xfe]));try fail("unexpected patch")} catch Failure.message(let s){try expect(s.contains("Unsupported"),"reject unsupported game hash")}
    try expect(callBytes(0x100,0x200)==[0xe8,0xfb,0,0,0],"relative x86 call construction")
    let log="[0296.78] XCom_Maps: , Plot_Test, , 9.91\n[0307.26] Log: --- LOADING MOVIE TIME: 37.2 sec ---\n"
    let m=parseMarkers(log);try expect(m.map==9.91 && m.movie==37.2,"real-style engine log markers")
    let autoLog="[0014.48] Log: Log file open, date\r\n[0152.78] XCom_Maps: , Plot_Test, , 8.63\r\n[0159.90] Log: --- LOADING MOVIE TIME: 27.1 sec ---\r\n[0184.63] Log: Log file closed, date\r\n"
    let auto=automaticLogSnapshot(autoLog)
    try expect(auto.cleanlyClosed && auto.map=="Plot_Test" && auto.mapSeconds==8.63 && auto.loadingMovieSeconds==27.1,"automatic log captures unique ordered original engine markers")
    try expect(!automaticLogSnapshot(autoLog+autoLog).orderedUniqueLoad,"duplicate automatic engine markers rejected")
    try expect(!automaticLogSnapshot(String(autoLog.dropLast(2))).cleanlyClosed,"partial final record cannot establish clean exit")
    let brokenAuto=automaticLogSnapshot("[0014.48] Log: Log file open, date\n[0159.90] Log: --- LOADING MOVIE TIME: 27.1 sec ---\n")
    try expect(!brokenAuto.orderedUniqueLoad && brokenAuto.mapSeconds==nil,"movie without actual map is incomplete")
    let qualificationArgs=try autoTestQualificationArguments(input:URL(fileURLWithPath:"/tmp/BenchmarkInput.save"))
    try expect(qualificationArgs.contains("-FORCELOGFLUSH") && qualificationArgs.contains("-AutoTestSave=/private/tmp/BenchmarkInput.save") && !qualificationArgs.contains("-benchmark"),"qualification uses original auto-test flags and explicit private file, not fixed-step benchmark mode")
    let autoPreferences=Data("<registry><key name=\"HKEY_CURRENT_USER\"><key name=\"Software\"><key name=\"MacDoze\"><key name=\"Config\"><value name=\"ExtraCommandLine\" type=\"string\">-nostartupmovies -allowconsole</value><value name=\"ExtraCommandLineEnabled\" type=\"integer\">0</value><value name=\"GameCannotQuit\" type=\"integer\">1</value></key></key></key></key></registry>".utf8)
    let input=URL(fileURLWithPath:"/tmp/BenchmarkInput.save")
    let privateCommand=try autoTestQualificationPreferences(autoPreferences,input:input)
    try verifyAutoTestQualificationPreferences(privateCommand,input:input)
    try verifyStandardDiagnosticPreferences(autoPreferences)
    do{try verifyStandardDiagnosticPreferences(privateCommand);try fail("standard diagnostic accepted AutoTest route")}catch Failure.message(let reason){try expect(reason.contains("ordinary launch"),"standard diagnostic refuses injected AutoTest and map override") }
    try expect(String(data:privateCommand,encoding:.utf8)!.contains("-DEFAULTMAP=XComShell?AutoTests=1") && String(data:privateCommand,encoding:.utf8)!.contains("-nostartupmovies -allowconsole") && String(data:privateCommand,encoding:.utf8)!.contains("GameCannotQuit\" type=\"integer\">1"),"qualification appends exact Feral activation and preserves unrelated settings")
    do{_=try autoTestQualificationPreferences(privateCommand,input:input);try fail("conflicting auto flags accepted")}catch Failure.message(let s){try expect(s.contains("conflicting"),"autotest preference refuses duplicate launch flags")}
    let telemetryNames=["telemetry_start","native_tables_verified","engine_running_flag","shell_ui_initialised","exact_input_dispatched","exact_input_dispatch_return","tactical_finish_load_return","tactical_hud_initialised","telemetry_shutdown"]
    let telemetryText=telemetryNames.enumerated().map{"\($0.offset)\t\($0.offset*1000000000)\t\($0.element)\n"}.joined()
    let observed=BenchmarkTelemetrySnapshot.parse(telemetryText)
    try expect(!observed.qualifiedSequence && observed.engineStartupSeconds==2 && observed.shellInitialisedSeconds==3 && observed.loadToTacticalUISeconds==nil,"legacy AutoTest events remain diagnostic only")
    try expect(!BenchmarkTelemetrySnapshot.parse(telemetryText.replacingOccurrences(of:"exact_input_dispatched",with:"other_input_dispatched")).qualifiedSequence,"wrong input cannot qualify a benchmark")
    try expect(!BenchmarkTelemetrySnapshot.parse(telemetryText.replacingOccurrences(of:"tactical_hud_initialised",with:"player_turn_event")).qualifiedSequence,"tactical HUD initialization cannot be inferred from a player event")
    try expect(!BenchmarkTelemetrySnapshot.parse(String(telemetryText.dropLast())).valid,"truncated telemetry refused")
    try expect(!BenchmarkTelemetrySnapshot.parse(telemetryText.replacingOccurrences(of:"telemetry_shutdown",with:"refused_native_slot")).valid,"failed native verification event rejected")
    let observer=BenchmarkTelemetry(library:URL(fileURLWithPath:"/tmp/XCOMTelemetry.dylib"))
    let stockCommand=try observer.command(existing:["/tmp/game"],input:URL(fileURLWithPath:"/tmp/BenchmarkInput.save"),directory:URL(fileURLWithPath:"/tmp/Telemetry"),original:true)
    let metalCommand=try observer.command(existing:["/usr/bin/env","DYLD_INSERT_LIBRARIES=/tmp/accel.dylib","X2A=alloc,find,loc,read,metal","/tmp/game"],input:URL(fileURLWithPath:"/tmp/BenchmarkInput.save"),directory:URL(fileURLWithPath:"/tmp/Telemetry"),original:false)
    try expect(stockCommand[1]=="DYLD_INSERT_LIBRARIES=/private/tmp/XCOMTelemetry.dylib" && metalCommand[1]=="DYLD_INSERT_LIBRARIES=/private/tmp/XCOMTelemetry.dylib:/tmp/accel.dylib" && metalCommand.contains("X2A=alloc,find,loc,read,metal"),"byte-identical observer first on both private benchmark profiles; performance hooks remain separate")
    let readOnlyCommand=try observer.command(existing:["/tmp/game"],input:input,directory:URL(fileURLWithPath:"/tmp/Telemetry"),original:true,readOnly:true)
    try expect(readOnlyCommand.contains("X2B_MODE=diagnostic-readonly-v1") && !readOnlyCommand.contains("X2B_MODE=qualification-v1"),"read-only observer has a distinct explicit mode")
    let readOnlyEvents=BenchmarkTelemetrySnapshot.parse(telemetryText.replacingOccurrences(of:"native_tables_verified",with:"native_tables_readonly"))
    try expect(readOnlyEvents.valid && !readOnlyEvents.qualifiedSequence,"read-only diagnostic never qualifies a comparison even with synthetic later callbacks")
    let driverNames=["telemetry_start","driver_native_tables_verified_v5","engine_running_flag","driver_shell_wait_save_table","driver_shell_save_table_ready","driver_shell_ready","driver_load_clicked","driver_original_load_screen_initialised","driver_load_click_return","driver_manager_exact_roundtrip","driver_manager_version_verified","driver_manager_dlc_verified","driver_private_input_bytes_verified","driver_original_delegate_verified","driver_load_slot_dispatched","driver_load_slot_return","driver_manager_exact_read_complete","driver_original_callback_success","driver_manager_read_return","tactical_finish_load_return","tactical_hud_initialised","driver_tick_after_boundary","driver_movie_finished","driver_engine_quit_verified","driver_quit_requested","driver_engine_quit_return","telemetry_shutdown"]
    func trace(_ values:[String])->BenchmarkTelemetrySnapshot {
        BenchmarkTelemetrySnapshot.parse(values.enumerated().map{"\($0.offset)\t\($0.offset*1000000000)\t\($0.element)\n"}.joined())
    }
    let driverTxt=driverNames.enumerated().map{"\($0.offset)\t\($0.offset*1000000000)\t\($0.element)\n"}.joined()
    let driverFixture=trace(driverNames)
    try expect(driverFixture.qualifiedSequence && driverFixture.loadToTacticalUISeconds==6,"direct native slot, exact copied input, original read and callback, tactical/HUD and quit order")
    for (required,refusal) in [("driver_manager_exact_roundtrip","driver_refused_save_identity"),("driver_manager_version_verified","driver_refused_version"),("driver_manager_dlc_verified","driver_refused_dlc"),("driver_private_input_bytes_verified","driver_refused_save_identity"),("driver_original_delegate_verified","driver_refused_callback_abi"),("driver_manager_exact_read_complete","driver_refused_read_completion"),("driver_original_callback_success","driver_refused_read_completion")] {
        try expect(!trace(driverNames.filter{$0 != required}).qualifiedSequence,"missing "+required+" cannot qualify")
        try expect(!trace(driverNames.map{$0==required ? refusal:$0}).qualifiedSequence,"refused "+required+" cannot qualify")
        try expect(!trace(driverNames.flatMap{$0==required ? [$0,$0]:[$0]}).qualifiedSequence,"duplicate "+required+" cannot qualify")
    }
    try expect(!trace(driverNames.map{$0=="driver_native_tables_verified_v5" ? "driver_native_tables_verified":$0}).qualifiedSequence,"legacy driver never qualifies")
    try expect(!trace(driverNames.filter{$0 != "driver_shell_save_table_ready"}).qualifiedSequence,"native table readiness before click is mandatory")
    try expect(!trace(driverNames.map{$0=="driver_native_tables_verified_v5" ? "driver_native_tables_verified_v2":$0}).qualifiedSequence,"v2 traces cannot qualify the corrected route")
    var wrongReady=driverNames
    wrongReady.swapAt(wrongReady.firstIndex(of:"driver_shell_save_table_ready")!,wrongReady.firstIndex(of:"driver_load_clicked")!)
    try expect(!trace(wrongReady).qualifiedSequence,"save table readiness must precede original Load click")
    var synchronous=driverNames
    synchronous.remove(at:synchronous.firstIndex(of:"driver_load_slot_return")!)
    synchronous.insert("driver_load_slot_return",at:synchronous.firstIndex(of:"driver_manager_read_return")!+1)
    try expect(trace(synchronous).qualifiedSequence,"synchronous original read callback valid within native dispatch")
    var wrongOrder=driverNames
    wrongOrder.swapAt(wrongOrder.firstIndex(of:"driver_manager_exact_read_complete")!,wrongOrder.firstIndex(of:"driver_original_callback_success")!)
    try expect(!trace(wrongOrder).qualifiedSequence,"callback before genuine read cannot qualify")
    let observedManual=["telemetry_start","driver_native_tables_verified","engine_running_flag","driver_shell_ready","driver_load_clicked","driver_load_screen_observed","driver_native_init_load","driver_refused_other_load","tactical_finish_load_return","telemetry_shutdown"].enumerated().map{"\($0.offset)\t\($0.offset*1_000_000_000)\t\($0.element)\n"}.joined()
    let manualSnapshot=BenchmarkTelemetrySnapshot.parse(observedManual)
    try expect(manualSnapshot.valid && !manualSnapshot.qualifiedSequence && manualSnapshot.diagnosticOtherLoadToFinishSeconds==1,"manual loading keeps native finish diagnostic but never qualifies comparison")
    let manualTrial=AutomaticQualificationResult(status:0,endedNormally:true,termination:"Exit status 0",diagnosticOnly:false,snapshot:auto,telemetry:manualSnapshot,launchToMovieObserved:nil,duration:10)
    let failedPair=AutomaticPairResult(order:["Stock","Optimised Metal"],trials:["Stock":manualTrial])
    try expect(!failedPair.comparable && failedPair.reportText.contains("Unverified manual/other load to native finish: 1.00 s") && failedPair.reportText.contains("Optimised Metal: Not run") && !failedPair.reportText.contains("Plot_Test"),"readable incomplete report retains diagnostic timing without map identity or comparison")
    try expect(!BenchmarkTelemetrySnapshot.parse(driverTxt.replacingOccurrences(of:"driver_engine_quit_verified",with:"driver_shell_observed")).qualifiedSequence,"original engine quit route must be verified")
    try expect(!trace(driverNames.map{$0=="driver_native_tables_verified_v5" ? "driver_native_tables_verified_v3":$0}).qualifiedSequence,"v3 traces cannot qualify v4 quit lifecycle")
    try expect(!trace(driverNames.filter{$0 != "driver_tick_after_boundary"}).qualifiedSequence,"completed native tick must be after exact tactical boundary")
    try expect(!trace(driverNames.map{$0=="driver_native_tables_verified_v5" ? "driver_native_tables_verified_v4":$0}).qualifiedSequence,"v4 AppKit traces never qualify native v5")
    try expect(!trace(driverNames.filter{$0 != "driver_movie_finished"}).qualifiedSequence,"loading movie state is source-observed, never inferred")
    try expect(!trace(driverNames.filter{$0 != "driver_engine_quit_return"}).qualifiedSequence,"original non-forced exit request must return")
    let diagnosticNames=["telemetry_start","driver_native_tables_verified","engine_running_flag","driver_native_init_observed","driver_native_init_other_screen","driver_other_message_manager","driver_native_focus_shell","driver_shell_wait_load_button","driver_load_button_no_menu_subclass"]
    let diagnosticText=diagnosticNames.enumerated().map{"\($0.offset)\t\($0.offset*1000000000)\t\($0.element)\n"}.joined()
    let diagnosticFixture=BenchmarkTelemetrySnapshot.parse(diagnosticText)
    try expect(diagnosticFixture.valid && !diagnosticFixture.qualifiedSequence && diagnosticFixture.shellInitialisedSeconds==nil,"bounded native callback diagnostics alone never qualify a shell or benchmark")
    try expect(!BenchmarkTelemetrySnapshot.parse(diagnosticText.replacingOccurrences(of:"driver_other_message_manager",with:"arbitrary_runtime_class_name")).valid,"arbitrary runtime names are refused by the telemetry parser")
    let driverCommand=try observer.command(existing:["/tmp/game"],input:input,directory:URL(fileURLWithPath:"/tmp/Telemetry"),original:true,selectedFilename:"save_Test")
    try expect(driverCommand.contains("X2B_MODE=direct-save-dispatch-v5") && driverCommand.contains("X2B_SELECTED_FILENAME=save_Test") && !driverCommand.contains(where:{$0.contains("AUTOTEST")}),"standard driver receives selected basename without AutoTest")
    let dup=parseMarkers(log+log);try expect(dup.map==nil && dup.movie==nil,"ambiguous markers refused")
    let time=parseMarkers("[0065.43] Log: OnlineEventMgr waited 0.00 seconds")
    try expect(time.map==nil && time.movie==nil,"save checkpoint not confused with menu")
    let quoted=try safeQuote(URL(fileURLWithPath:"/Volumes/Test Folder/\"quote\""))
    try expect(quoted.contains("\\\""),"sandbox path escaping")
    try expect(canonicalPath(URL(fileURLWithPath:"/var"))==canonicalPath(URL(fileURLWithPath:"/private/var")),"physical sandbox path canonicalisation")
    try expect(!beneath(URL(fileURLWithPath:"/tmp/game-other"),URL(fileURLWithPath:"/tmp/game")),"path prefix boundary")
    let policy=try sandboxPolicy(deny:[URL(fileURLWithPath:"/tmp/source")],canary:URL(fileURLWithPath:"/tmp/canary"))
    try expect(policy.contains("deny file-write*") && policy.contains("/tmp/source") && policy.contains("/tmp/canary"),"protect source and isolation canary")
    let preference="""
    <registry>
      <key name="HKEY_CURRENT_USER"><key name="Software"><key name="IndirectX"><key name="Direct3D"><key name="Config">
          <value name="UseMTGL" type="integer">1</value>
          <value name="Other" type="integer">7</value>
      </key></key></key></key></key>
    </registry>
    """
    for newline in ["\n","\r\n"] {
        let data=Data(preference.replacingOccurrences(of:"\n",with:newline).utf8)
        let metal=try renderPreference(data,target:.on)
        try expect(try preferenceState(metal).0 == .on,"renderer preference switched structurally")
        try expect(try renderPreference(metal,target:.absent)==data,"renderer byte-exact restore")
    }
    let command=try MetalAccelerator(library:URL(fileURLWithPath:"/tmp/accel.dylib")).command(executable:URL(fileURLWithPath:"/tmp/game"),logDirectory:URL(fileURLWithPath:"/tmp/log"))
    try expect(command.contains("X2A=alloc,find,loc,read,metal") && !command.contains(where:{$0.contains("X2A_FPS") || $0.contains("trace")}),"only the five verified parts handed off")
    let flag=CancellationFlag();try flag.check();flag.cancel()
    do {try flag.check();try fail("cancel ignored")} catch Failure.message(let s){try expect(s.contains("cancelled"),"cancel prevents pending launch")}
    let lease=try GameLease()
    do {_=try GameLease();try fail("two concurrent leases allowed")} catch Failure.message(let s){try expect(s.contains("already"),"exclusive launch lease")}
    withExtendedLifetime(lease){}
    try expect(try playSpaceAccepted(available:UInt64(147.9*Double(gib)),boot:45*gib,estimated:2*gib,existing:false),"147.9 GiB accepts measured small Play profile")
    try expect(!benchmarkSpaceAccepted(available:149*gib,boot:45*gib,estimated:2*gib),"benchmark still rejects 149 GiB")
    try expect(try playSpaceAccepted(available:4*gib,boot:45*gib,estimated:100*gib,existing:true),"existing profile requires no fresh staging reserve")
    try expect(!(try playSpaceAccepted(available:19*gib,boot:45*gib,estimated:2*gib,existing:false)),"fresh Play protects 20 GiB minimum")
    try expect(!(try playSpaceAccepted(available:30*gib,boot:45*gib,estimated:21*gib,existing:false)),"fresh Play protects full logical size plus reserve")
    try expect(!(try playSpaceAccepted(available:100*gib,boot:39*gib,estimated:2*gib,existing:false)),"fresh Play protects internal 40 GiB minimum")
    try expect(actualExitStatus(7<<8)==7 && actualExitStatus(0)==0 && actualExitStatus(9)==137,"Game Mode process exit status preserves normal code and signal")
    try expect(UUIDSuffix("GameSession-00000000-0000-0000-0000-000000000000",prefix:"GameSession-") && !UUIDSuffix("GameSession-../other",prefix:"GameSession-"),"session identifiers constrained to owned UUID path")
    let knownExit=try process("/bin/sh",["-c","sleep 0.3; exit 7"],output:FileHandle.nullDevice)
    let exitMonitor=try SessionExitMonitor(pid:knownExit.processIdentifier)
    let status=try exitMonitor.wait();knownExit.waitUntilExit()
    try expect(status==7 && knownExit.terminationStatus==7,"kernel exit-monitor matches real process exit status")
    let primary=GameDisplay(id:"primary",name:"Primary",index:0,primary:true,width:2560,height:1440),secondary=GameDisplay(id:"second",name:"Second",index:1,primary:false,width:3440,height:1440)
    try expect(displayIndex(selection:"second",connected:[primary,secondary],current:0)==1,"stable UUID maps to current secondary ordinal")
    try expect(displayIndex(selection:"second",connected:[primary],current:1)==0 && displayIndex(selection:"",connected:[primary],current:1)==0,"disconnected or stale display falls back to primary")
    try expect(displayIndex(selection:"",connected:[primary,secondary],current:1)==nil,"valid current game display preserved by default")
    let displayData=Data("<registry><key name=\"HKEY_CURRENT_USER\"><key name=\"Software\"><key name=\"Feral Interactive\"><key name=\"XCOM 2 WotC\"><key name=\"Setup\"><value name=\"SelectedDisplay\" type=\"integer\">1</value><value name=\"ScreenW\" type=\"integer\">3440</value></key></key></key></key></key></registry>".utf8)
    let changedDisplay=try displayPreference(displayData,target:0)
    try expect(try selectedDisplayPreference(changedDisplay)==0 && String(data:changedDisplay,encoding:.utf8)!.contains(">3440</value>"),"display preference changes exact field without changing resolution")
    try expect(try displayPreference(changedDisplay,target:1)==displayData,"display preference byte-exact restore")
    let hudBase=["HOME":"/tmp/private-home","PATH":"/usr/bin","MTL_HUD_ENABLED":"0","MTL_HUD_LOGGING_ENABLED":"1","MTL_OTHER":"untouched","UNRELATED":"keep"]
    let hudOn=playGameEnvironment(hudBase,profile:.metal,showMetalHUD:true)
    try expect(hudOn["MTL_HUD_ENABLED"]=="1" && hudOn["MTL_HUD_LOGGING_ENABLED"]==nil,"Metal HUD is enabled only by process-local display flag; no logging")
    try expect(hudOn["HOME"]==hudBase["HOME"] && hudOn["PATH"]==hudBase["PATH"] && hudOn["MTL_OTHER"]==hudBase["MTL_OTHER"] && hudOn["UNRELATED"]==hudBase["UNRELATED"],"Metal HUD preserves other process environment variables")
    try expect(playGameEnvironment(hudBase,profile:.metal,showMetalHUD:false)["MTL_HUD_ENABLED"]==nil,"HUD disabled does not pass an inherited enable flag")
    try expect(playGameEnvironment(hudBase,profile:.stock,showMetalHUD:true)["MTL_HUD_ENABLED"]==nil && playGameEnvironment(hudBase,profile:.resource,showMetalHUD:true)["MTL_HUD_ENABLED"]==nil,"HUD flag never added to Stock or Optimised Intel")
    try expect(ModType.fromTags("war of the chosen, voice, gameplay") == .voice && ModType.fromTags("ui, gameplay") == .interface,"mod type follows exact descriptor tags only")
    try expect(ModType.fromTags("war of the chosen, creative team") == .unknown && ModType.fromTags(nil) == .unknown,"unknown or absent mod classification remains uncategorised")
    let declarations=parseDependencies("""
    [First CHModDependency]
    +RequiredMods="SECOND"
    +IncompatibleMods="Third"
    +IgnoreRequiredMods="Included"
    [Other Section]
    +RequiredMods="IgnoreThis"
    """)
    try expect(declarations.count==1 && declarations[0].required==["SECOND"] && declarations[0].incompatible==["Third"],"Highlander exact dependency section and quoted IDs")
    let override=parseOverrides("""
    [Engine.Engine]
    +ModClassOverrides=(BaseGameClass="UIBase", ModClass="First.UIOverride")
    [Other]
    +ModClassOverrides=(BaseGameClass="NotEngine", ModClass="Ignore")
    """)
    try expect(override.count==1 && override.first?.base=="UIBase","class overrides restricted to Engine.Engine")
    let a=ModEntry(id:"First",title:"First",source:"Local",tags:nil,requiresWotC:true,version:nil,ambiguous:false,details:ModDetails(dependencies:declarations,overrides:override))
    let b=ModEntry(id:"Second",title:"Second",source:"Local",tags:nil,requiresWotC:true,version:nil,ambiguous:false)
    let c=ModEntry(id:"Third",title:"Third",source:"Local",tags:nil,requiresWotC:true,version:nil,ambiguous:false,details:ModDetails(overrides:[ModOverride(base:"UIBase",replacement:"Third.UIOverride")]))
    let checkInventory=ModInventory(enabled:["First","Third"],entries:[a,b,c])
    let checks=checkInventory.checks(["First","Third"])
    try expect(checks.contains{$0.fixEnable=="Second"} && checks.contains{$0.kind=="Declared conflict"} && checks.contains{$0.kind=="Potential class conflict"},"installed required fix, declared conflict and potential class overlap")
    try expect(!checkInventory.checks(["First","Second"]).contains{$0.kind=="Required mod disabled"},"enabled dependency resolves case-insensitively")
    try expect(safeWorkshopID("12345")=="12345" && safeWorkshopID("../123")==nil && safeWorkshopID("0")==nil,"only numeric positive Workshop IDs link")
    try expect(collectionID("https://steamcommunity.com/sharedfiles/filedetails/?id=2165341111")=="2165341111" && collectionID("2165341111")=="2165341111" && collectionID("https://evil.example/sharedfiles/filedetails/?id=123")==nil && collectionID("https://steamcommunity.com@evil.example/sharedfiles/filedetails/?id=123")==nil && collectionID("https://steamcommunity.com/sharedfiles/filedetails/?id=1&id=2")==nil,"Workshop URL parser accepts only genuine Steam URL or numeric ID")
    try expect(safeWorkshopPreviewURL("https://images.steamusercontent.com/ugc/1342586528570090205/925213DCEEC1BC95678508DF0D8CCD86E41210E4/") != nil && safeWorkshopPreviewURL("https://evil.example/ugc/1/") == nil && safeWorkshopPreviewURL("https://images.steamusercontent.com@evil.example/ugc/1/") == nil && safeWorkshopPreviewURL("http://images.steamusercontent.com/ugc/1/") == nil && safeWorkshopPreviewURL("https://images.steamusercontent.com/other/1/") == nil,"only verified public Steam CDN artwork URLs accepted")
    let longWarClass=classifyWorkshop(title:"LWOTC + RPGO Core Collection",description:"Untested so far",tags:[])
    try expect(longWarClass.experience == .longWar && longWarClass.difficulty == .unknown,"Long War experience does not imply difficulty or tested compatibility")
    let harderClass=classifyWorkshop(title:"RPGO Supersoldiers Modpack",description:"This pack aims to send massive armies at your squad",tags:["War of the Chosen"])
    try expect(harderClass.experience == .hardcore && harderClass.difficulty == .harder,"creator challenge claim takes precedence over framework")
    try expect(classifyWorkshop(title:"FMJ's Amalgamation Modlist",description:"Personal collection of plugins",tags:["Gameplay"]).experience == .tactical,"explicit class overhaul category")
    try expect(classifyWorkshop(title:"소녀전선2 필수모드",description:"",tags:["War of the Chosen"]).experience == .cosmetic,"explicit themed collection title")
    try expect(classifyWorkshop(title:"XCOM2 WOTC",description:"Mine",tags:["Gameplay"]).experience == .mixed,"broad gameplay metadata never invents difficulty or genre")
    try expect(classifyWorkshop(title:"[WOTC] Core Collection",description:"This preserves the overall gameplay experience",tags:["UI"]).experience == .vanilla,"stated vanilla-style creator scope")
    let ranking="Most Popular (One Week) Browsing: Collections "+(1...11).map{n in "<a href=\"https://steamcommunity.com/sharedfiles/filedetails/?id=\(n)\">Image</a><a href=\"https://steamcommunity.com/sharedfiles/filedetails/?id=\(n)\">Title</a>"}.joined()
    try expect(try rankedCollectionIDs(ranking)==(1...10).map(String.init),"weekly ranking preserves first card order and deduplicates image links")
    do{_=try rankedCollectionIDs("Most Popular (One Week) Browsing: Collections");try fail("empty ranking accepted")}catch Failure.message(let reason){try expect(reason.contains("ranking page"),"refuse malformed or incomplete ranking")}
    let workshopEntry=ModEntry(id:"RealDescriptor",title:"A workshop mod",source:"Steam Workshop",tags:nil,requiresWotC:true,version:nil,ambiguous:false,details:ModDetails(workshopID:"123"))
    let workshopInventory=ModInventory(enabled:[],entries:[workshopEntry])
    let refs=[workshopReference("123"),workshopReference("456"),"RealDescriptor"]
    try expect(workshopInventory.resolveWorkshopReferences(refs)==["RealDescriptor","workshop:456"] && workshopInventory.missing(workshopInventory.resolveWorkshopReferences(refs))==["workshop:456"],"Workshop references resolve only by verified descriptor and retain missing ID in order")
    let shared=SharedModPreset(name:"Test",ids:["First","SECOND","first"])
    let imported=try SharedModPreset.decode(JSONEncoder().encode(shared))
    try expect(imported.name=="Test" && imported.ids==["First","SECOND"],"portable profile shares ordered deduplicated IDs only")
    let preview=ModImportReview(profile:SharedModPreset(name:"Portable",ids:["Third","Missing","First"]),inventory:checkInventory)
    try expect(preview.rows.map(\.modID)==["Third","Missing","First"] && preview.rows[1].unresolved && preview.checks.contains{$0.fixEnable=="Second"},"import review preserves ordered missing identifiers and identifies installed disabled dependencies before acceptance")
    do{_=try SharedModPreset.decode(Data("{\"schema\":1,\"name\":\"Bad\",\"ids\":[\"../escape\"]}".utf8));try fail("invalid shared IDs accepted")}catch Failure.message(let message){try expect(message.contains("invalid"),"profile import refuses path-like IDs")}
    let ids=["First[WOTC]","second","FIRST[wotc]"]
    try expect(orderedMods(ids)==["First[WOTC]","second"],"mod preset preserves original order and deduplicates identifiers")
    for nl in ["\n","\r\n"] {
        let text=["[Other]","ActiveMods=Unrelated","[Engine.XComModOptions]","; retained comment","ActiveMods=First[WOTC]","ActiveMods=second","Keep=1","[IniVersion]","0=1", ""].joined(separator:nl)
        var data=Data([0xef,0xbb,0xbf]);data.append(Data(text.utf8))
        let config=try ModConfig(data)
        try expect(config.ids==["First[WOTC]","second"],"exact mod config section and actual-style bracket identifiers")
        try expect(try config.replacing(config.ids)==data,"source enabled preset is byte-exact")
        let changed=try config.replacing(["second","First[WOTC]","SECOND"])
        try expect(try ModConfig(changed).ids==["second","First[WOTC]"],"ordered mod preset round-trip")
        let vanilla=try config.replacing([])
        try expect(try ModConfig(vanilla).ids.isEmpty && String(data:vanilla,encoding:.utf8)!.contains("ActiveMods=Unrelated") && String(data:vanilla,encoding:.utf8)!.contains("Keep=1"),"vanilla only removes active rows from correct section")
    }
    do{_=try ModConfig(Data("[Engine.XComModOptions]\n+ActiveMods=Other".utf8));try fail("unexpected mod directive accepted")}catch Failure.message(let s){try expect(s.contains("Unsupported"),"ambiguous mod array directive refused")}
    try expect(startupArguments(true)==["-nostartupmovies"] && startupArguments(false).isEmpty,"startup-only argument, no story movie suppression")
    let options=Data("<registry><value name=\"ExtraCommandLine\" type=\"string\">-nostartupmovies -allowconsole</value><value name=\"ExtraCommandLineEnabled\" type=\"integer\">1</value></registry>".utf8)
    let removed=try removeInheritedStartupFlag(options)
    try expect(String(data:removed,encoding:.utf8)!.contains(">-allowconsole</value>") && !String(data:removed,encoding:.utf8)!.contains("-nostartupmovies"),"only inherited startup flag removed, other command-line options preserved")
    try expect(try removeInheritedStartupFlag(removed)==removed,"startup flag removal idempotent")
    // A real isolated helper process against disposable data only; no XCOM launch.
    let root=URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("XCOM2Fixture-"+UUID().uuidString)
    try fm.createDirectory(at:root,withIntermediateDirectories:false)
    defer{try? fm.removeItem(at:root)}
    let singleTrial=path(root,"SingleSaveTrial"),singleHome=path(singleTrial,"Home"),singleFolder=path(singleHome,gameSupportRelative+"/"+campaignRelative+"/SaveData")
    try fm.createDirectory(at:singleFolder,withIntermediateDirectories:true)
    let contents=Data("verified copy".utf8),other=Data("other copy".utf8)
    try contents.write(to:path(singleFolder,"save_Test"));try other.write(to:path(singleFolder,"save_Other"));try Data("profile".utf8).write(to:path(singleFolder,"profile.bin"))
    let held=try isolateBenchmarkSave(home:singleHome,trial:singleTrial,sourceName:"save_Test",expectedHash:hash(contents))
    try expect(try hashFile(path(singleFolder,"save_Test"))==hash(contents) && Data(contentsOf:path(held,"save_Other"))==other && fm.fileExists(atPath:path(singleFolder,"profile.bin").path) && !fm.fileExists(atPath:path(singleFolder,"save_Other").path),"single-save fixture preserves nonselected copied save and profile, verifies exact selected hash")
    let escapeTrial=path(root,"EscapeSaveTrial"),escapeHome=path(escapeTrial,"Home"),escapeFolder=path(escapeHome,gameSupportRelative+"/"+campaignRelative+"/SaveData")
    try fm.createDirectory(at:escapeFolder,withIntermediateDirectories:true)
    let outside=path(root,"outside-save");try other.write(to:outside);try contents.write(to:path(escapeFolder,"save_Test"));try fm.createSymbolicLink(at:path(escapeFolder,"save_Escape"),withDestinationURL:outside)
    do{_=try isolateBenchmarkSave(home:escapeHome,trial:escapeTrial,sourceName:"save_Test",expectedHash:hash(contents));try fail("symlink accepted")}catch Failure.message(let reason){try expect(reason.contains("Unexpected private save") && Data(contentsOf:outside)==other && !fm.fileExists(atPath:path(escapeTrial,"RetainedBenchmarkSaves").path),"single-save staging refuses a symlink before moving any other file")}
    let thumbnailFolder=path(root,"PreviewFixture");try fm.createDirectory(at:thumbnailFolder,withIntermediateDirectories:false)
    let localPreview=path(thumbnailFolder,"Mod Preview.jpg");try Data([0xff,0xd8,0xff]).write(to:localPreview)
    let localRef=discoverModPreview(folder:thumbnailFolder,descriptorImage:nil)
    try expect(localRef?.fileName=="Mod Preview.jpg" && localRef.flatMap(verifiedPreviewURL)==localPreview,"actual local Workshop preview convention recognised")
    let linkedPreview=path(thumbnailFolder,"external.png")
    try fm.createSymbolicLink(at:linkedPreview,withDestinationURL:localPreview)
    try expect(verifiedPreviewURL(ModPreviewReference(folder:thumbnailFolder,fileName:"external.png"))==nil,"symlinked preview refused")
    try Data([0xff,0xd8,0xff]).write(to:path(thumbnailFolder,"ModPreview.jpg"))
    try expect(discoverModPreview(folder:thumbnailFolder,descriptorImage:nil)==nil,"ambiguous preview rejected unless explicitly named")
    try expect(discoverModPreview(folder:thumbnailFolder,descriptorImage:"ModPreview.jpg")?.fileName=="ModPreview.jpg","descriptor explicitly identifies one local preview")
    let real=path(root,"RealSupport"),link=path(root,"LinkedSupport")
    try fm.createDirectory(at:real,withIntermediateDirectories:false)
    try fm.createDirectory(at:path(real,"XCOM 2 WotC"),withIntermediateDirectories:false)
    try fm.createSymbolicLink(at:link,withDestinationURL:real)
    let linked=path(link,"XCOM 2 WotC"),resolved=canonicalURL(linked)
    try directory(resolved)
    try expect(canonicalPath(linked)==canonicalPath(path(real,"XCOM 2 WotC")),"legitimate linked support ancestor accepted after physical resolution")
    let home=path(root,"Home"),tmp=path(root,"Tmp"),canary=path(root,"canary"),sb=path(root,"fixture.sb")
    try fm.createDirectory(at:home,withIntermediateDirectories:false)
    try fm.createDirectory(at:tmp,withIntermediateDirectories:false)
    let privateConfig=path(home,gameSupportRelative+"/"+modConfigRelative)
    try fm.createDirectory(at:privateConfig.deletingLastPathComponent(),withIntermediateDirectories:true)
    let originalConfig=Data("[Engine.XComModOptions]\nActiveMods=Example\n".utf8)
    let sourceConfig=path(root,"source.ini");try originalConfig.write(to:sourceConfig);try originalConfig.write(to:privateConfig)
    try applyPrivateMods(ModSelection(ids:[]),home:home)
    try expect(try ModConfig(Data(contentsOf:privateConfig)).ids.isEmpty && Data(contentsOf:sourceConfig)==originalConfig,"private preset apply leaves disposable source untouched")
    try applyPrivateMods(ModSelection(ids:["Example"]),home:home)
    try expect(try ModConfig(Data(contentsOf:privateConfig)).ids==["Example"],"private preset restore")
    try fm.removeItem(at:privateConfig);try fm.createSymbolicLink(at:privateConfig,withDestinationURL:sourceConfig)
    do{try applyPrivateMods(ModSelection(ids:[]),home:home);try fail("linked mod config accepted")}catch Failure.message(let s){try expect(s.contains("outside"),"private mod config symlink escape refused")}
    let displayPrefs=path(home,gameSupportRelative+"/Preferences Data"),displayMarker=path(root,"display-session.json")
    try displayData.write(to:displayPrefs)
    let session=DisplaySession(marker:displayMarker,home:home)
    try session.enable(0)
    try expect(try selectedDisplayPreference(Data(contentsOf:displayPrefs))==0 && fm.fileExists(atPath:displayMarker.path),"display session writes only disposable private profile")
    try session.settle()
    try expect(try Data(contentsOf:displayPrefs)==displayData && !fm.fileExists(atPath:displayMarker.path),"display session restores exact prior preference on return")
    try Data("fixture".utf8).write(to:canary)
    try sandboxPolicy(deny:[canary],canary:canary).write(to:sb,atomically:false,encoding:.utf8)
    var env=ProcessInfo.processInfo.environment;env["HOME"]=home.path;env["CFFIXED_USER_HOME"]=home.path;env["TMPDIR"]=tmp.path+"/"
    guard let helper=Bundle.main.executableURL else{try fail("Missing helper executable")}
    try wait("/usr/bin/sandbox-exec",["-f",sb.path,helper.path,"--probe",home.path,tmp.path,canary.path],env:env)
    try expect(try Data(contentsOf:canary)==Data("fixture".utf8),"real isolation probe protects canary and permits private write")
}
