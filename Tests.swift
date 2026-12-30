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
    let hudBase=["HOME":"/tmp/private-home","PATH":"/usr/bin","MTL_HUD_ENABLED":"0","MTL_HUD_LOGGING_ENABLED":"1","MTL_OTHER":"untouched","UNRELATED":"keep"]
    let hudOn=playGameEnvironment(hudBase,profile:.metal,showMetalHUD:true)
    try expect(hudOn["MTL_HUD_ENABLED"]=="1" && hudOn["MTL_HUD_LOGGING_ENABLED"]==nil,"Metal HUD is enabled only by process-local display flag; no logging")
    try expect(hudOn["HOME"]==hudBase["HOME"] && hudOn["PATH"]==hudBase["PATH"] && hudOn["MTL_OTHER"]==hudBase["MTL_OTHER"] && hudOn["UNRELATED"]==hudBase["UNRELATED"],"Metal HUD preserves other process environment variables")
    try expect(playGameEnvironment(hudBase,profile:.metal,showMetalHUD:false)["MTL_HUD_ENABLED"]==nil,"HUD disabled does not pass an inherited enable flag")
    try expect(playGameEnvironment(hudBase,profile:.stock,showMetalHUD:true)["MTL_HUD_ENABLED"]==nil && playGameEnvironment(hudBase,profile:.resource,showMetalHUD:true)["MTL_HUD_ENABLED"]==nil,"HUD flag never added to Stock or Optimised Intel")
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
    try Data("fixture".utf8).write(to:canary)
    try sandboxPolicy(deny:[canary],canary:canary).write(to:sb,atomically:false,encoding:.utf8)
    var env=ProcessInfo.processInfo.environment;env["HOME"]=home.path;env["CFFIXED_USER_HOME"]=home.path;env["TMPDIR"]=tmp.path+"/"
    guard let helper=Bundle.main.executableURL else{try fail("Missing helper executable")}
    try wait("/usr/bin/sandbox-exec",["-f",sb.path,helper.path,"--probe",home.path,tmp.path,canary.path],env:env)
    try expect(try Data(contentsOf:canary)==Data("fixture".utf8),"real isolation probe protects canary and permits private write")
}
