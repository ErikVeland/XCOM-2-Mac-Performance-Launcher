import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct Measurement {
    var menu:Double?
    var tactical:Double?
    var map:Double?
    var movie:Double?
    var status:Int32?
    var complete:Bool {status==0 && menu != nil && tactical != nil}
}
@MainActor final class Model:ObservableObject {
    @Published var game:URL?=storedGameOrDiscover()
    @Published var support:URL=defaultSupport()
    @Published var playDestination:URL=storedPlayDestination(storedGameOrDiscover(),support:defaultSupport())
    @Published var playChoice:GameProfile = .resource {didSet{if profileChecked{UserDefaults.standard.set(playChoice.rawValue,forKey:"preferredGameProfile")}}}
    @Published var benchmarkChoice:GameProfile = .resource
    @Published var metalAvailable=false
    private var profileChecked=false
    @Published var profileChecking=true
    @Published var skipIntro=UserDefaults.standard.object(forKey:"skipIntroVideos") as? Bool ?? true {didSet{UserDefaults.standard.set(skipIntro,forKey:"skipIntroVideos")}}
    @Published var showMetalHUD=UserDefaults.standard.object(forKey:"showMetalHUD") as? Bool ?? false {didSet{UserDefaults.standard.set(showMetalHUD,forKey:"showMetalHUD")}}
    @Published var inventory:ModInventory?
    @Published var modError:String?
    @Published var presets:[ModPreset]=[]
    @Published var selectedPreset="current" {didSet{persistPresets()}}
    @Published var confirmModChange=false
    private var presetKey:String?
    @Published var playProfile:PlayProfile?
    @Published var playLog:URL?
    @Published var saves:[URL]=[]
    @Published var save:URL?
    @Published var destination:URL?
    @Published var stage="launcher"
    @Published var status="Ready to play."
    @Published var busy=false
    @Published var reverse=false
    @Published var cancelled=false
    @Published var current=""
    @Published var measurements:[String:Measurement]=[:]
    @Published var previousReports:[String]=[]
    @Published var session:Session?
    @Published var allocatedFolder:URL?
    private var enabledModCount=0
    private var token=CancellationFlag()
    private var launchClock:Double?
    private var tacticalClock:Double?
    var order:[String] {reverse ? [benchmarkChoice.rawValue,GameProfile.stock.rawValue]:[GameProfile.stock.rawValue,benchmarkChoice.rawValue]}
    var ready:Bool {game != nil && save != nil && destination != nil}
    init(){refreshSaves();save=nil;destination=nil;refreshMods();checkProfile();applyLocalIcon()}
    func checkProfile(){
        profileChecked=false;profileChecking=true;metalAvailable=false
        let installed=game
        Task.detached(priority:.utility){[weak self] in
            let supported=installed.map{(try? hashFile(path($0,binaryRelative)))==verifiedOriginal} ?? false
            let available=supported && MetalAccelerator.available
            await MainActor.run{[weak self] in
                guard let self,self.game==installed else{return}
                self.metalAvailable=available
                let previous=UserDefaults.standard.string(forKey:"preferredGameProfile").flatMap(GameProfile.init(rawValue:))
                self.playChoice=previous == .metal && !available ? .resource:(previous ?? (available ? .metal:.resource))
                self.benchmarkChoice=available ? .metal:.resource
                self.profileChecked=true;self.profileChecking=false
            }
        }
    }
    func refreshMods(){
        presetKey=nil;selectedPreset="current";presets=[];inventory=nil;modError=nil
        guard let game else{return}
        do{inventory=try ModInventory.read(game:game,support:support)}catch{modError=error.localizedDescription;return}
        let key="modPresets."+hash(Data((canonicalPath(game)+"\n"+canonicalPath(support)).utf8));presetKey=key
        if let data=UserDefaults.standard.data(forKey:key),let saved=try? JSONDecoder().decode([ModPreset].self,from:data){presets=saved}
        if let saved=UserDefaults.standard.string(forKey:key+".selection"),saved=="vanilla" || saved=="current" || presets.contains(where:{$0.id.uuidString==saved}){selectedPreset=saved}
    }
    func persistPresets(){guard let key=presetKey else{return};if let data=try? JSONEncoder().encode(presets){UserDefaults.standard.set(data,forKey:key)};UserDefaults.standard.set(selectedPreset,forKey:key+".selection")}
    var editablePreset:Int?{presets.firstIndex{$0.id.uuidString==selectedPreset}}
    var selectedMods:ModSelection?{guard let inventory else{return nil};return ModSelection(ids:selectedPreset=="current" ? inventory.enabled:selectedPreset=="vanilla" ? []:(editablePreset.map{presets[$0].ids} ?? inventory.enabled))}
    var presetName:String {selectedPreset=="current" ? "Current installed mods":selectedPreset=="vanilla" ? "Vanilla / No Mods":(editablePreset.map{presets[$0].name} ?? "Current installed mods")}
    func duplicatePreset(){guard let selection=selectedMods else{return};let preset=ModPreset(id:UUID(),name:presetName+" copy",ids:selection.ids);presets.append(preset);selectedPreset=preset.id.uuidString;persistPresets()}
    func renamePreset(_ name:String){if let i=editablePreset,!name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{presets[i].name=name;persistPresets()}}
    func toggleMod(_ id:String){guard let i=editablePreset else{return};if let j=presets[i].ids.firstIndex(where:{modKey($0)==modKey(id)}){presets[i].ids.remove(at:j)}else{presets[i].ids.append(id)};persistPresets()}
    func moveMod(_ id:String,offset:Int){guard let i=editablePreset,let j=presets[i].ids.firstIndex(where:{modKey($0)==modKey(id)}),presets[i].ids.indices.contains(j+offset) else{return};presets[i].ids.swapAt(j,j+offset);persistPresets()}
    func removePreset(){guard let i=editablePreset else{return};presets.remove(at:i);selectedPreset="current";persistPresets()}

    func refreshSaves(){
        saves=sourceSaves(support)
        save=saves.count>1 ? saves[1]:saves.first
    }
    func select(_ kind:String){
        let p=NSOpenPanel();p.allowsMultipleSelection=false
        p.canChooseDirectories=kind != "game";p.canChooseFiles=kind=="game"
        if kind=="game" {p.allowedContentTypes=[.applicationBundle];p.message="Choose your installed XCOM 2 WotC.app."}
        else if kind=="support"{p.message="Choose the Feral Interactive XCOM 2 WotC application-support folder."}
        else if kind=="playDestination"{p.message="Choose a local APFS folder for your private Play profile.";p.directoryURL=playDestination}
        else if kind=="existingPlay"{p.message="Choose the existing Play-… folder or its XCOM 2 Performance Launcher container.";p.directoryURL=playDestination}
        else{p.message="Choose a local APFS volume or folder for private benchmark copies."}
        if p.runModal() == .OK,let u=p.url {
            let value=u.resolvingSymlinksInPath().standardizedFileURL
            if kind=="game"{game=canonicalURL(value);UserDefaults.standard.set(game?.path,forKey:"selectedGamePath");playDestination=storedPlayDestination(game,support:support);refreshMods();checkProfile();applyLocalIcon()}
            else if kind=="support"{support=canonicalURL(value);playDestination=storedPlayDestination(game,support:support);refreshSaves();refreshMods()}
            else if kind=="playDestination" || kind=="existingPlay"{
                guard let game else{status="Choose the installed game first.";return}
                do {
                    let selected=try PlayEngine.selectDestination(value,game:game,support:support,existingOnly:kind=="existingPlay")
                    playDestination=selected;playProfile=nil;playLog=nil
                    UserDefaults.standard.set(selected.path,forKey:playPreferenceKey(game,support));status="Play location selected."
                }catch{status=error.localizedDescription}
            }
            else {destination=canonicalURL(value)}
        }
    }
    var bundledIcon:NSImage {Bundle.main.url(forResource:"LauncherIcon",withExtension:"icns").flatMap(NSImage.init(contentsOf:)) ?? NSImage(systemSymbolName:"shield",accessibilityDescription:"Launcher icon") ?? NSImage()}
    var localLogo:NSImage? {
        guard let game else{return nil}
        return NSImage(contentsOf:path(game,"Contents/Resources/wotc-splash.bmp"))
    }
    func applyLocalIcon(){
        if let game,let icon=NSImage(contentsOf:path(game,"Contents/Resources/GameIcon.icns")) {NSApp?.applicationIconImage=icon}
    }
    var playStorageSummary:String {
        guard let game else{return "Choose your installed game first."}
        let inputs=PlayInputs(game:game,support:support,destination:playDestination)
        if let profile=try? PlayEngine.profile(inputs),fm.fileExists(atPath:profile.root.path){
            return (try? PlayEngine.checkOwner(profile)) != nil ? "Existing private profile • no new staging required":"Existing profile must pass validation before Play"
        }
        if let available=try? playDestination.resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity,available>=0 {
            return String(format:"New private profile • %.1f GiB available",Double(available)/Double(gib))
        }
        return "Play location unavailable. Choose an existing local APFS folder."
    }
    var storageSummary:String {
        guard let destination else{return "Select test folder"}
        do {
            let n=try BenchmarkEngine.storage(destination)
            return String(format:"%.1f GiB free · 150 GiB required",Double(n)/Double(gib))
        } catch{return error.localizedDescription}
    }
    var storageReady:Bool {
        guard let destination,let n=try? BenchmarkEngine.storage(destination) else{return false}
        return n>=minimumScratch
    }
    func beginPlay(confirmed:Bool=false) {
        guard !busy,let game else{status="Choose the installed War of the Chosen app.";return}
        let inputs=PlayInputs(game:game,support:support,destination:playDestination)
        guard let selection=selectedMods,let inventory else{status=modError ?? "Mod inventory not available.";return}
        guard inventory.missing(selection.ids).isEmpty else{status="Selected preset has missing or ambiguous mods. Open Mod Manager.";return}
        let config=(try? PlayEngine.profile(inputs.canonicalised)).map{path($0.home,gameSupportRelative+"/"+modConfigRelative)}
        let existing=config.flatMap{try? ModConfig(Data(contentsOf:$0)).ids} ?? inventory.enabled
        if existing != selection.ids && !confirmed {confirmModChange=true;return}
        let selected=playChoice,skip=skipIntro,hud=showMetalHUD
        token=CancellationFlag();let flag=token
        busy=true;cancelled=false;stage="playPreparing";status="Checking your installation…"
        Task.detached(priority:.userInitiated){[self] in
            do {
                let (profile,run,log,renderer)=try PlayEngine.launch(inputs,choice:selected,mods:selection,expectedPrior:ModSelection(ids:existing),skipIntro:skip,showMetalHUD:hud,cancel:flag,progress:{message in
                    Task{@MainActor in if !self.cancelled{self.status=message}}
                })
                await MainActor.run {
                    self.playProfile=profile;self.playLog=log
                    self.stage="playing";self.status="XCOM 2 is running. Your progress is saved in the private play profile."
                }
                let process=run.process;process.waitUntilExit();try renderer.settle();withExtendedLifetime(run){}
                let result=process.terminationStatus
                let original=try hashFile(inputs.binary)
                await MainActor.run{
                    self.busy=false;self.stage="launcher"
                    self.status=original==verifiedOriginal ? (result==0 ? "Game closed. Private progress retained.":"Game closed with exit status "+String(result)+". See launch log."):"Original game changed externally. Stop and verify the installation."
                }
            } catch {
                await MainActor.run{self.busy=false;self.stage="launcher";self.status=error.localizedDescription}
            }
        }
    }
    func showBenchmark(){guard !busy else{return};if save==nil{refreshSaves()};stage="setup";status="Compare the stock and optimised game using the same save."}
    func showLauncher(){guard !busy else{return};stage="launcher";status="Ready to play."}
    func revealProfile(){if let p=playProfile{NSWorkspace.shared.activateFileViewerSelecting([p.root])}}
    func revealLog(){if let p=playLog{NSWorkspace.shared.activateFileViewerSelecting([p])}}
    func prepare(){
        guard !busy,let game,let save,let destination else{return}
        let inputs=Inputs(game:game,support:support,save:save,destination:destination)
        guard let selection=selectedMods,let inventory,inventory.missing(selection.ids).isEmpty else{status="Select a valid mod preset before benchmarking.";return}
        let selected=benchmarkChoice,skip=skipIntro
        token=CancellationFlag();let flag=token
        busy=true;cancelled=false;allocatedFolder=nil;stage="preparing";status="Verifying your installation…";measurements=[:]
        Task.detached(priority:.userInitiated){ [self] in
            do {
                let result=try BenchmarkEngine.prepare(inputs,compare:selected,mods:selection,skipIntro:skip,cancel:flag,allocated:{ root in
                    Task{@MainActor in self.allocatedFolder=root}
                },progress:{ message in
                    Task{@MainActor in if !self.cancelled{self.status=message}}
                })
                await MainActor.run{
                    self.session=result;self.allocatedFolder=result.directory;self.enabledModCount=result.mods;self.busy=false
                    self.stage=self.cancelled ? "cancelled":"ready"
                    self.status=self.cancelled ? "Cancelled. Private copies retained.":"Both matched profiles are ready."
                }
            } catch {
                await MainActor.run{self.busy=false;self.stage=self.cancelled ? "cancelled":"error";self.status=error.localizedDescription}
            }
        }
    }
    func start(){
        guard !busy,let session,let name=order.first(where:{measurements[$0]?.status == nil}) else{return}
        current=name;measurements[name]=Measurement();busy=true;stage="starting";status="Verifying and starting "+name+"…"
        launchClock=nil;tacticalClock=nil
        token=CancellationFlag();let flag=token
        Task.detached(priority:.userInitiated){[self] in
            do {
                let run=try BenchmarkEngine.launch(session,name,cancel:flag)
                let p=run.process
                let started=ProcessInfo.processInfo.systemUptime
                await MainActor.run{self.launchClock=started;if !self.cancelled{self.stage="menu";self.status="Wait for the main menu to respond."}}
                p.waitUntilExit()
                withExtendedLifetime(run){}
                let status=p.terminationStatus
                let marker:Markers
                if let url=session.trials[name]?.logs,let log=try? String(contentsOf:url,encoding:.utf8) {marker=parseMarkers(log)}
                else{marker=Markers()}
                let originalHash=try hashFile(session.inputs.binary)
                await MainActor.run{
                    self.busy=false
                    self.measurements[name]?.status=status
                    self.measurements[name]?.map=marker.map
                    self.measurements[name]?.movie=marker.movie
                    guard originalHash==verifiedOriginal else{self.stage="error";self.status="Original game changed externally. Do not use this comparison.";return}
                    if self.cancelled{self.stage="cancelled";self.status="Cancelled. Private copies retained."}
                    else if self.measurements[name]?.complete != true{self.stage="error";self.status="Incomplete or failed run. No performance comparison."}
                    else if self.order.allSatisfy({self.measurements[$0]?.complete==true}){self.stage="complete";self.status="Matched benchmark complete."}
                    else{self.stage="ready";self.status="First run complete. Start the other profile."}
                }
            } catch {
                await MainActor.run{self.busy=false;self.stage=self.cancelled ? "cancelled":"error";self.status=error.localizedDescription}
            }
        }
    }
    func menuReady(){guard stage=="menu",let t=launchClock else{return};measurements[current]?.menu=ProcessInfo.processInfo.systemUptime-t;stage="loadStart"}
    func startLoad(){guard stage=="loadStart" else{return};tacticalClock=ProcessInfo.processInfo.systemUptime;stage="tactical"}
    func tacticalReady(){guard stage=="tactical",let t=tacticalClock else{return};measurements[current]?.tactical=ProcessInfo.processInfo.systemUptime-t;stage="quit";status="Timing captured. Quit XCOM normally."}
    func cancel(){token.cancel();cancelled=true;stage=busy ? "cancelPending":"cancelled";status=busy ? "Stopping after the current operation. If XCOM is open, quit normally.":"Cancelled. No original files changed."}
    func cleanup(){
        guard !busy,let root=allocatedFolder,let destination else{return}
        do{try BenchmarkEngine.cleanupOwned(root,destination:destination);self.session=nil;self.allocatedFolder=nil;status="Private test copies removed."}
        catch{status=error.localizedDescription}
    }
    func reset(){
        guard !busy,allocatedFolder==nil else{return}
        if stage=="complete"{previousReports.append(report())}
        reverse.toggle();cancelled=false;measurements=[:];stage="setup";status="Ready for another test, with order reversed."
    }
    func seconds(_ n:Double?)->String{n.map{String(format:"%.1f s",$0)} ?? "—"}
    func compare(_ key:KeyPath<Measurement,Double?>)->String{
        guard measurements["Stock"]?.complete==true,measurements[benchmarkChoice.rawValue]?.complete==true,
              let b=measurements["Stock"]?[keyPath:key],let o=measurements[benchmarkChoice.rawValue]?[keyPath:key],
              b>0 else{return "—"}
        let d=b-o
        if abs(d)<0.05{return "No measurable difference"}
        return String(format:"%.1f s %@ (%.1f%%)",abs(d),d>0 ? "faster":"slower",100*abs(d)/b)
    }
    func report()->String{
        var result=["XCOM 2: War of the Chosen — performance launcher","Feral 1.3.2 / supported Steam executable","Run order: "+order.joined(separator:" then "),"Private local benchmark. No campaign name, user path or mod identity exported.","Enabled mods: "+String(enabledModCount),"Skip intro videos: "+((session?.skipIntro ?? skipIntro) ? "On":"Off"),"Identical starting config and shader cache; OS cache warmth uncontrolled.","Timings marked by the player include task-switching and reaction time.",""]
        for name in order {
            if let m=measurements[name]{result += [name,"Main menu: "+seconds(m.menu),"Tactical ready: "+seconds(m.tactical),"Engine map: "+seconds(m.map),"Loading movie: "+seconds(m.movie),""]}
        }
        result += ["Main menu: "+compare(\.menu),"Tactical: "+compare(\.tactical),"Samples: "+String(measurements.values.filter(\.complete).count)+" completed runs (one per profile).","FPS unavailable: no matched presentation telemetry.","Repeat in reverse order and compare consistency before claiming performance gains."]
        return result.joined(separator:"\n")
    }
    func export(){
        let panel=NSSavePanel();panel.allowedContentTypes=[.plainText];panel.nameFieldStringValue="XCOM2-Benchmark.txt"
        if panel.runModal() == .OK,let u=panel.url{
            do{try (previousReports+[report()]).joined(separator:"\n\n--- Repeat ---\n\n").write(to:u,atomically:true,encoding:.utf8)}
            catch{status=error.localizedDescription}
        }
    }
}
struct BenchmarkTable:View {
    @ObservedObject var model:Model
    var body:some View {
        Grid(alignment:.leading,horizontalSpacing:18,verticalSpacing:9) {
            GridRow {Text("MEASUREMENT").font(.caption.weight(.semibold));Text("STOCK").font(.caption.weight(.semibold));Text(model.benchmarkChoice.rawValue).font(.caption.weight(.semibold));Text("DIFFERENCE").font(.caption.weight(.semibold))}
            Divider()
            GridRow {Text("Main menu");Text(model.seconds(model.measurements["Stock"]?.menu));Text(model.seconds(model.measurements[model.benchmarkChoice.rawValue]?.menu));Text(model.compare(\.menu))}
            GridRow {Text("Tactical ready");Text(model.seconds(model.measurements["Stock"]?.tactical));Text(model.seconds(model.measurements[model.benchmarkChoice.rawValue]?.tactical));Text(model.compare(\.tactical))}
            GridRow {Text("Engine map");Text(model.seconds(model.measurements["Stock"]?.map));Text(model.seconds(model.measurements[model.benchmarkChoice.rawValue]?.map));Text(model.compare(\.map))}
            GridRow {Text("Loading movie");Text(model.seconds(model.measurements["Stock"]?.movie));Text(model.seconds(model.measurements[model.benchmarkChoice.rawValue]?.movie));Text(model.compare(\.movie))}
        }.font(.subheadline)
    }
}
struct MainView:View {
    @StateObject var m=Model()
    @State private var preview=false
    @State private var confirmCleanup=false
    @State private var settings=false
    @State private var showMods=false
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:16) {
                if let art=m.localLogo {
                    Image(nsImage:art).resizable().scaledToFit().frame(width:180,height:104)
                        .clipShape(RoundedRectangle(cornerRadius:8))
                        .accessibilityLabel("War of the Chosen title artwork from your installed game")
                } else {
                    Image(nsImage:m.bundledIcon).resizable().scaledToFit().frame(width:86,height:86)
                }
                VStack(alignment:.leading,spacing:5) {
                    Text("XCOM 2: War of the Chosen").font(.title2.weight(.semibold))
                    Text("Mac Performance Launcher").font(.subheadline)
                    Text("Independent beta").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {settings=true} label:{Image(systemName:"gearshape")}
                    .buttonStyle(.borderless).accessibilityLabel("Settings").disabled(m.busy)
            }
            Divider()
            if m.stage=="launcher" || m.stage=="playPreparing" || m.stage=="playing" {
                VStack(alignment:.leading,spacing:14) {
                    Picker("Game profile",selection:$m.playChoice) {
                        ForEach(GameProfile.allCases){Text($0.rawValue).tag($0)}
                    }.pickerStyle(.segmented).disabled(m.busy || m.profileChecking)
                    if m.profileChecking {Text("Checking installed game compatibility…").font(.caption).foregroundStyle(.secondary)} else if !m.metalAvailable {Text("Optimised Metal requires the verified game and Apple silicon accelerator. Optimised Intel is available as the fallback.").font(.caption).foregroundStyle(.secondary)}
                    Text(m.playChoice.summary)
                        .font(.subheadline).foregroundStyle(.secondary)
                    if m.playChoice == .metal && !m.metalAvailable {Text("This Metal profile is unavailable on this Mac or build.").font(.caption).foregroundStyle(.orange)}
                    Label(m.game == nil ? "Game not detected" : "War of the Chosen detected",systemImage:m.game == nil ? "exclamationmark.triangle":"checkmark.circle")
                        .foregroundStyle(m.game == nil ? Color.orange:Color.secondary)
                    if m.game==nil {Button("Choose installed game…"){m.select("game")}}
                    if m.busy {ProgressView().controlSize(.small)}
                    Text(m.status).font(.subheadline).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                    HStack(spacing:18) {
                        Toggle("Skip intro videos",isOn:$m.skipIntro).disabled(m.busy)
                        Toggle("Show Metal HUD",isOn:$m.showMetalHUD).disabled(m.busy || m.playChoice != .metal || !m.metalAvailable)
                            .help("Show Apple’s real-time graphics overlay for the Optimised Metal game only. Does not change the Benchmark or system settings.")
                    }
                    HStack{Label(m.playDestination.lastPathComponent,systemImage:"folder").help(m.playDestination.path);Spacer();Button("Choose Play location…"){m.select("playDestination")}.disabled(m.busy);Button("Use existing profile…"){m.select("existingPlay")}.disabled(m.busy)}
                    Text(m.playStorageSummary).font(.caption).foregroundStyle(.secondary)
                    HStack(spacing:12) {
                        Button {m.beginPlay()} label:{Label("Play XCOM 2",systemImage:"play.fill")}
                            .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                            .disabled(m.busy || m.profileChecking || m.game==nil || (m.playChoice == .metal && !m.metalAvailable))
                        Button("Mod Manager…"){showMods=true}.disabled(m.busy || m.inventory==nil)
                        Button("Benchmark…"){m.showBenchmark()}.disabled(m.busy)
                        if m.stage=="playPreparing" {Button("Cancel"){m.cancel()}}
                    }
                    Text(m.presetName+" · "+String(m.selectedMods?.ids.count ?? 0)+" enabled").font(.caption).foregroundStyle(.secondary)
                    Text("Your first launch creates a private play profile. All game profiles share that copy's saves and progress; the original Steam saves remain intact.").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        if m.playProfile != nil {Button("Show play profile in Finder"){m.revealProfile()}}
                        if m.playLog != nil {Button("Show launch log"){m.revealLog()}}
                    }
                }
            } else {
                HStack {
                    Text("Performance benchmark").font(.headline)
                    Spacer()
                    Button("Back to launcher"){m.showLauncher()}.disabled(m.busy)
                }
                HStack {
                    if m.busy{ProgressView().controlSize(.small)}
                    Text(m.status).font(.subheadline).fixedSize(horizontal:false,vertical:true)
                }
                switch m.stage {
                case "setup":
                    VStack(alignment:.leading,spacing:12){
                        Picker("Compare with Stock",selection:$m.benchmarkChoice) {
                            Text(GameProfile.resource.rawValue).tag(GameProfile.resource)
                            if m.metalAvailable {Text(GameProfile.metal.rawValue).tag(GameProfile.metal)}
                        }
                        Text("Mod preset: "+m.presetName+" ("+String(m.selectedMods?.ids.count ?? 0)+")").font(.subheadline)
                        if m.selectedMods?.ids != m.inventory?.enabled {Text("This preset differs from your original save’s mod set. The selected benchmark save may not load.").font(.caption).foregroundStyle(.orange)}
                        Toggle("Skip intro videos",isOn:$m.skipIntro)
                        Picker("Save",selection:$m.save) {
                            Text("Select a save").tag(URL?.none)
                            ForEach(m.saves,id:\.self){Text($0.lastPathComponent).tag(Optional($0))}
                        }.disabled(m.saves.isEmpty)
                        row("Test folder",m.destination?.lastPathComponent ?? "Choose a local APFS volume"){m.select("destination")}
                        Text(m.storageSummary).font(.caption).foregroundStyle(.secondary)
                        Toggle("Reverse run order",isOn:$m.reverse)
                        HStack {
                            Button("Prepare benchmark"){m.prepare()}.buttonStyle(.borderedProminent).disabled(!m.ready || !m.storageReady)
                            Button(preview ? "Hide preview":"Preview results"){preview.toggle()}
                        }
                        if preview{BenchmarkTable(model:m)}
                        Text("Two separate private copies start with identical game settings, save and shader cache. The stock profile is compared against the resource-loading patch.").font(.caption).foregroundStyle(.secondary)
                    }
                case "preparing","starting":Text("Preparing and verifying private copies…")
                case "ready":
                    Text(m.save?.lastPathComponent ?? "").font(.headline).textSelection(.enabled)
                    Text("Load this save in both runs, then quit without saving.").foregroundStyle(.secondary)
                    Button("Start "+(m.order.first(where:{m.measurements[$0]?.status == nil}) ?? m.benchmarkChoice.rawValue)){m.start()}.buttonStyle(.borderedProminent).disabled(m.busy)
                case "menu":
                    Text("1. Wait until the main menu responds, then switch back here.")
                    Button("Menu ready"){m.menuReady()}.buttonStyle(.borderedProminent)
                case "loadStart":
                    Text("2. Highlight the selected save in Load Game. Switch here and start timing, then return to XCOM and load.")
                    Button("Start tactical timing"){m.startLoad()}.buttonStyle(.borderedProminent)
                case "tactical":
                    Text("3. When you can control your soldiers, return here immediately.")
                    Button("Tactical view ready"){m.tacticalReady()}.buttonStyle(.borderedProminent)
                case "quit":Text("4. Quit XCOM normally. Actual engine timings will be checked.")
                case "complete":
                    BenchmarkTable(model:m)
                    Text("Two completed runs. Manual times include app switching and reaction time; engine markers are components, not total load time. FPS unavailable. OS cache warmth uncontrolled.").font(.caption).foregroundStyle(.secondary)
                    Button("Save report…"){m.export()}
                case "cancelPending","cancelled":Text("Quit XCOM normally. Private copies are retained.")
                default:Text("No result is calculated for an incomplete or failed benchmark.")
                }
                HStack {
                    if m.allocatedFolder != nil && !m.busy && ["complete","cancelled","error"].contains(m.stage) {Button("Remove test copies…"){confirmCleanup=true}}
                    if m.allocatedFolder==nil && !m.busy && ["complete","cancelled","error"].contains(m.stage) {Button("New benchmark"){m.reset()}}
                    Spacer()
                    if !["setup","complete","cancelled","error"].contains(m.stage){Button("Cancel benchmark"){m.cancel()}}
                }
            }
        }.padding(24).frame(minWidth:590,idealWidth:650).onAppear{m.applyLocalIcon()}
            .sheet(isPresented:$settings) {
                VStack(alignment:.leading,spacing:16) {
                    Text("Launcher settings").font(.title2.weight(.semibold))
                    row("Game",m.game?.lastPathComponent ?? "Not detected"){m.select("game")}
                    row("Save folder",m.support.lastPathComponent){m.select("support")}
                    row("Play location",m.playDestination.lastPathComponent){m.select("playDestination")}
                    Button("Use existing profile…"){m.select("existingPlay")}
                    Text(m.playStorageSummary).font(.caption).foregroundStyle(.secondary)
                    row("Benchmark location",m.destination?.lastPathComponent ?? "Choose"){m.select("destination")}
                    Text("Choose a writable local APFS folder outside the original game and Steam files. New Play profiles require a minimum 20 GiB (or actual copy size plus 10 GiB), and 40 GiB internal. Benchmark copies still require 150 GiB and 40 GiB internal. Existing verified Play profiles do not need fresh staging.").font(.caption).foregroundStyle(.secondary)
                    HStack{Spacer();Button("Done"){settings=false}.keyboardShortcut(.defaultAction)}
                }.padding(24).frame(minWidth:570)
            }
            .sheet(isPresented:$showMods){ModsView(m:m)}
            .confirmationDialog("Change mods for this private play profile?",isPresented:$m.confirmModChange,titleVisibility:.visible){Button("Apply preset and play"){m.beginPlay(confirmed:true)};Button("Cancel",role:.cancel){}} message:{Text("Changing enabled mods can make existing campaign saves incompatible. Your original saves and Steam mod subscriptions are untouched. Restore Current installed mods from the organiser before loading an existing campaign if needed.")}
            .confirmationDialog("Remove private benchmark copies?",isPresented:$confirmCleanup,titleVisibility:.visible) {
                Button("Remove test copies",role:.destructive){m.cleanup()}
                Button("Cancel",role:.cancel){}
            } message:{Text("Original game and persistent play saves are not removed.")}
    }
    func row(_ label:String,_ value:String,action:@escaping()->Void)->some View {
        HStack(alignment:.firstTextBaseline) {Text(label).font(.subheadline.weight(.medium)).frame(width:125,alignment:.leading);Text(value).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary);Spacer();Button("Choose…",action:action).accessibilityLabel("Choose "+label)}
    }
}
struct GUI:App {
    var body:some Scene{WindowGroup("XCOM 2 Mac Performance Launcher"){MainView()}.windowResizability(.contentSize)}
}
@main struct Entry {
    static func main(){
        let args=CommandLine.arguments
        do{
            if args.count==5,args[1]=="--probe" {
                try canaryProbe(home:URL(fileURLWithPath:args[2]),tmp:URL(fileURLWithPath:args[3]),canary:URL(fileURLWithPath:args[4]));return
            }
            if args.count==3,args[1]=="--verify-local-patch" {
                let u=URL(fileURLWithPath:args[2]);let before=try Data(contentsOf:u);let after=try patchExecutable(before)
                let changed=zip(before,after).filter{$0.0 != $0.1}.count
                guard changed==31 else{try fail("Unexpected changed-byte count.")}
                print("Verified supplied original and patched hashes, 31 changed bytes, no files written.");return
            }
            if args.count==4,args[1]=="--verify-mod-inventory" {
                let game=URL(fileURLWithPath:args[2]),support=URL(fileURLWithPath:args[3])
                let inventory=try ModInventory.read(game:game,support:support)
                let original=try Data(contentsOf:path(support,modConfigRelative)),config=try ModConfig(original)
                guard try config.replacing(inventory.enabled)==original,try ModConfig(config.replacing([])).ids.isEmpty else{try fail("Actual mod configuration round-trip failed.")}
                let preferences=try Data(contentsOf:path(support,"Preferences Data"));_=try removeInheritedStartupFlag(preferences)
                print("Installed descriptors: \(inventory.entries.count); enabled mods: \(inventory.enabled.count); missing or ambiguous: \(inventory.missing(inventory.enabled).count). Current preset is byte-exact; vanilla and startup preference verified in memory. No files written.");return
            }
            if args.count==3,args[1]=="--verify-metal-preferences" {
                let bytes=try Data(contentsOf:URL(fileURLWithPath:args[2]))
                let initial=try preferenceState(bytes).0
                let changed=try renderPreference(bytes,target:.on)
                guard try preferenceState(changed).0 == .on,try renderPreference(changed,target:initial)==bytes else{try fail("Metal preference round-trip failed.")}
                _=try MetalAccelerator.require()
                print("Verified actual local Feral renderer preference set/restore in memory, embedded accelerator hash, no file written.");return
            }
            if args.count==5,args[1]=="--verify-play-storage" {
                let game=URL(fileURLWithPath:args[2]),support=URL(fileURLWithPath:args[3]),choice=URL(fileURLWithPath:args[4])
                let destination=try PlayEngine.selectDestination(choice,game:game,support:support,existingOnly:true)
                let source=try PlayEngine.validateInputs(PlayInputs(game:game,support:support,destination:defaultPlayDestination(game)))
                let app=try tree(source.game,allowedLinks:[source.gameRoot],hashFiles:false),user=try tree(source.support,allowedLinks:PlayEngine.allowedLinks(source),hashFiles:false)
                let size=2*app.values.reduce(UInt64(0)){$0+$1.bytes}+user.values.reduce(UInt64(0)){$0+$1.bytes}
                try PlayEngine.checkSpace(source.destination,estimated:size)
                let owned=try PlayEngine.profile(PlayInputs(game:canonicalURL(game),support:canonicalURL(support),destination:destination))
                try PlayEngine.verifyProfile(owned)
                print("Existing private Play profile selection and integrity verified. Fresh Play full logical size: \(size) bytes; required free space: \(try playRequiredSpace(estimated:size)) bytes. Actual default volume preflight passed. No files written or game launched.");return
            }
            if args.count==5,args[1]=="--stage-metal-verify" {
                let input=PlayInputs(game:URL(fileURLWithPath:args[2]),support:URL(fileURLWithPath:args[3]),destination:URL(fileURLWithPath:args[4]))
                let profile=try PlayEngine.stage(input,cancel:CancellationFlag(),progress:{print($0)})
                let accelerator=try MetalAccelerator.require()
                let prefs=path(profile.home,gameSupportRelative+"/Preferences Data")
                let original=try Data(contentsOf:prefs)
                let renderer=RendererSession(marker:path(profile.root,"renderer-session.json"),preferences:prefs)
                try renderer.enable()
                do {
                    guard try preferenceState(Data(contentsOf:prefs)).0 == .on else{try fail("Copied Metal preference did not activate.")}
                    _=try PlayEngine.isolation(profile,verifyOnly:true)
                    let command=try accelerator.command(executable:path(profile.optimised,binaryRelative),logDirectory:profile.root)
                    guard command.contains("X2A=alloc,find,loc,read,metal") else{try fail("Unexpected Metal profile handoff.")}
                    try renderer.settle()
                    guard try Data(contentsOf:prefs)==original else{try fail("Copied renderer preference was not restored exactly.")}
                } catch {try? renderer.settle();throw error}
                print("Existing isolated play profile verified with exact patched game, source-backed accelerator hash, reversible Feral Metal preference and actual sandbox canary. No game launched.");return
            }
            if args.count==5,args[1]=="--stage-play-verify" {
                let input=PlayInputs(game:URL(fileURLWithPath:args[2]),support:URL(fileURLWithPath:args[3]),destination:URL(fileURLWithPath:args[4]))
                let profile=try PlayEngine.stage(input,cancel:CancellationFlag(),progress:{print($0)})
                try PlayEngine.verifyProfile(profile)
                _=try PlayEngine.isolation(profile,verifyOnly:true)
                print("Persistent shared play profile: exact Stock and Optimised executables, original source-copy proof, physical symlink resolution, isolated Foundation home and canary protection.")
                print("No game launched. Private staging path: "+profile.root.path);return
            }
            if args.count==4,args[1]=="--verify-layout" {
                let g=URL(fileURLWithPath:args[2]).resolvingSymlinksInPath()
                let support=canonicalURL(URL(fileURLWithPath:args[3]))
                let root=g.deletingLastPathComponent(),lib=root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                let workshops=Array(Set(steamLibraries()+[lib])).map{path($0,"steamapps/workshop/content/268500")}
                _=try tree(g,allowedLinks:[root],hashFiles:false)
                _=try tree(support,allowedLinks:workshops+[root],hashFiles:false)
                try directory(path(root,"XCOM2Data"))
                guard !sourceSaves(support).isEmpty else{try fail("No local compatible save.")}
                print("Verified detected game data, local profile layout, permitted symlinks and non-Ironman save discovery. No files written.");return
            }
            if args.count==2,args[1]=="--self-test"{try selfTest();return}
        }catch{fputs(error.localizedDescription+"\n",stderr);exit(1)}
        GUI.main()
    }
}

struct ModsView:View {
    @ObservedObject var m:Model
    @Environment(\.dismiss) private var dismiss
    @State private var search=""
    @State private var group="All"
    @State private var enabledOnly=false
    @State private var selected:String?
    @State private var rename=""
    var selection:[String]{m.selectedMods?.ids ?? []}
    var rows:[ModEntry]{
        let entries=m.inventory?.entries ?? []
        let missing=m.inventory?.missing(selection) ?? []
        let represented=Set(entries.map{modKey($0.id)})
        let extras=missing.filter{!represented.contains(modKey($0))}.map{ModEntry(id:$0,title:$0,source:"Missing",tags:nil,requiresWotC:nil,version:nil,ambiguous:false)}
        return (entries+extras).filter{e in
            (group=="All" || e.source==group) && (!enabledOnly || selection.contains(where:{modKey($0)==modKey(e.id)})) && (search.isEmpty || (e.title+" "+e.id+" "+(e.tags ?? "")).localizedCaseInsensitiveContains(search))
        }.sorted{a,b in
            if enabledOnly {return (selection.firstIndex(where:{modKey($0)==modKey(a.id)}) ?? Int.max)<(selection.firstIndex(where:{modKey($0)==modKey(b.id)}) ?? Int.max)}
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            Text("Mod Manager").font(.title2.weight(.semibold))
            HStack{
                Picker("Preset",selection:$m.selectedPreset){Text("Current installed mods").tag("current");Text("Vanilla / No Mods").tag("vanilla");ForEach(m.presets){Text($0.name).tag($0.id.uuidString)}}
                Button("Duplicate"){m.duplicatePreset();rename=m.presetName}
                Button("New empty preset"){m.selectedPreset="vanilla";m.duplicatePreset();rename="New preset";m.renamePreset(rename)}
            }
            if m.editablePreset != nil {HStack{TextField("Preset name",text:$rename).onSubmit{m.renamePreset(rename)};Button("Rename"){m.renamePreset(rename)};Button("Remove preset",role:.destructive){m.removePreset()}}}
            HStack{TextField("Search mods or tags",text:$search);Picker("Source",selection:$group){ForEach(["All","Steam Workshop","Local","Missing"],id:\.self){Text($0)}};Toggle("Enabled only / order",isOn:$enabledOnly)}
            let unresolved=m.inventory?.missing(selection).count ?? 0
            Text("\(m.inventory?.entries.count ?? 0) installed · \(selection.count) enabled · \(unresolved) missing or ambiguous").font(.subheadline).foregroundStyle(unresolved>0 ? Color.orange:Color.secondary)
            if m.editablePreset==nil{Text("Duplicate a built-in preset to edit it. Current installed mods restores the original enabled order.").font(.caption).foregroundStyle(.secondary)}
            List(rows,selection:$selected){entry in
                HStack(alignment:.top){
                    Toggle(isOn:Binding(get:{selection.contains(where:{modKey($0)==modKey(entry.id)})},set:{_ in m.toggleMod(entry.id)})){EmptyView()}.labelsHidden().disabled(m.editablePreset==nil).accessibilityLabel("Enable "+entry.title)
                    VStack(alignment:.leading,spacing:3){Text(entry.title).font(.body.weight(.medium));Text([entry.source,entry.ambiguous ? "Duplicate descriptor":nil,entry.requiresWotC==true ? "Requires WOTC":nil,entry.version.map{"Version "+$0},entry.tags].compactMap{$0}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)}
                    Spacer()
                    if let index=selection.firstIndex(where:{modKey($0)==modKey(entry.id)}){Text(String(index+1)).font(.caption).foregroundStyle(.secondary)}
                }.tag(entry.id)
            }.frame(minHeight:320)
            HStack{Button("Move earlier"){if let selected{m.moveMod(selected,offset:-1)}}.disabled(m.editablePreset==nil || selected==nil);Button("Move later"){if let selected{m.moveMod(selected,offset:1)}}.disabled(m.editablePreset==nil || selected==nil);Spacer();Button("Done"){dismiss()}.keyboardShortcut(.defaultAction)}.disabled(false)
            Text("Changes apply only when launching a private play profile. Original mods, subscriptions and saves stay untouched. Dependency and conflict information is not inferred.").font(.caption).foregroundStyle(.secondary)
        }.padding(24).frame(minWidth:750,minHeight:570).onAppear{rename=m.presetName}.onChange(of:m.selectedPreset){_,_ in rename=m.presetName;selected=nil}
    }
}
