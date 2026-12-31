import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ImageIO
import Darwin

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
    @Published var screenChoices:[GameDisplay]=[]
    @Published var screenUUID=UserDefaults.standard.string(forKey:"selectedGameDisplayUUID") ?? "" {didSet{UserDefaults.standard.set(screenUUID,forKey:"selectedGameDisplayUUID")}}
    @Published var preferGameMode=UserDefaults.standard.object(forKey:"preferGameMode") as? Bool ?? true {didSet{UserDefaults.standard.set(preferGameMode,forKey:"preferGameMode")}}
    @Published var showMetalHUD=UserDefaults.standard.object(forKey:"showMetalHUD") as? Bool ?? false {didSet{UserDefaults.standard.set(showMetalHUD,forKey:"showMetalHUD")}}
    @Published var focusedModID=UserDefaults.standard.string(forKey:"focusedModID") {didSet{if let focusedModID{UserDefaults.standard.set(focusedModID,forKey:"focusedModID")}}}
    @Published var inventory:ModInventory?
    @Published var modError:String?
    @Published var presets:[ModPreset]=[]
    @Published var annotations:[String:ModAnnotation]=[:]
    @Published var presetHistory:[PresetSnapshot]=[]
    @Published var modNotice=""
    @Published var pendingImport:SharedModPreset?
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
    @Published var automaticResult:AutomaticPairResult?
    @Published var session:Session?
    @Published var allocatedFolder:URL?
    private var enabledModCount=0
    private var token=CancellationFlag()
    private var launchClock:Double?
    private var tacticalClock:Double?
    var order:[String] {reverse ? [benchmarkChoice.rawValue,GameProfile.stock.rawValue]:[GameProfile.stock.rawValue,benchmarkChoice.rawValue]}
    var ready:Bool {game != nil && save != nil && destination != nil}
    init(){reloadScreens();refreshSaves();save=nil;destination=nil;refreshMods();checkProfile();applyLocalIcon()}
    func reloadScreens(){screenChoices=connectedGameDisplays()}
    var activeDisplayLabel:String {
        if !screenUUID.isEmpty,screenChoices.contains(where:{$0.id==screenUUID})==false{return "Selected display disconnected; primary display will be used."}
        return "Display selection applies only to the private game profile."
    }
    func displayForLaunch(privateProfile:Bool)->Int? {
        reloadScreens()
        let source=path(support,"Preferences Data")
        var prefs=source
        if privateProfile,let game,let p=try? PlayEngine.profile(PlayInputs(game:game,support:support,destination:playDestination)),fm.fileExists(atPath:path(p.home,gameSupportRelative+"/Preferences Data").path){prefs=path(p.home,gameSupportRelative+"/Preferences Data")}
        let current=(try? Data(contentsOf:prefs)).flatMap{try? selectedDisplayPreference($0)}
        return displayIndex(selection:screenUUID,connected:screenChoices,current:current)
    }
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
        let previousKey=presetKey
        presetKey=nil;selectedPreset="current";presets=[];annotations=[:];inventory=nil;modError=nil
        guard let game else{return}
        do{inventory=try ModInventory.read(game:game,support:support)}catch{modError=error.localizedDescription;return}
        let key="modPresets."+hash(Data((canonicalPath(game)+"\n"+canonicalPath(support)).utf8));presetKey=key
        if key != previousKey{presetHistory=[]}
        if let data=UserDefaults.standard.data(forKey:key),let saved=try? JSONDecoder().decode([ModPreset].self,from:data){presets=saved}
        if let data=UserDefaults.standard.data(forKey:key+".annotations"),let saved=try? JSONDecoder().decode([String:ModAnnotation].self,from:data){annotations=saved}
        if let saved=UserDefaults.standard.string(forKey:key+".selection"),saved=="vanilla" || saved=="current" || presets.contains(where:{$0.id.uuidString==saved}){selectedPreset=saved}
    }
    func persistPresets(){guard let key=presetKey else{return};if let data=try? JSONEncoder().encode(presets){UserDefaults.standard.set(data,forKey:key)};UserDefaults.standard.set(selectedPreset,forKey:key+".selection")}
    var editablePreset:Int?{presets.firstIndex{$0.id.uuidString==selectedPreset}}
    var selectedMods:ModSelection?{guard let inventory else{return nil};return ModSelection(ids:inventory.resolveWorkshopReferences(selectedPreset=="current" ? inventory.enabled:selectedPreset=="vanilla" ? []:(editablePreset.map{presets[$0].ids} ?? inventory.enabled)))}
    var presetName:String {selectedPreset=="current" ? "Current installed mods":selectedPreset=="vanilla" ? "Vanilla / No Mods":(editablePreset.map{presets[$0].name} ?? "Current installed mods")}
    func checkpoint(_ label:String) {
        presetHistory.append(PresetSnapshot(label:label,presets:presets,selection:selectedPreset))
        if presetHistory.count>50{presetHistory.removeFirst()}
    }
    func undoPreset(){guard !busy,let previous=presetHistory.popLast() else{return};presets=previous.presets;selectedPreset=previous.selection;persistPresets();modNotice="Undid "+previous.label}
    func choosePreset(_ id:String){guard !busy,id != selectedPreset else{return};checkpoint("preset switch");selectedPreset=id}
    func duplicatePreset(){guard !busy,let selection=selectedMods else{return};checkpoint("duplicate preset");let preset=ModPreset(id:UUID(),name:presetName+" copy",ids:editablePreset.map{presets[$0].ids} ?? selection.ids,workshopTitles:editablePreset.flatMap{presets[$0].workshopTitles});presets.append(preset);selectedPreset=preset.id.uuidString;persistPresets()}
    func newPreset(){guard !busy else{return};checkpoint("new preset");let preset=ModPreset(id:UUID(),name:"New preset",ids:[]);presets.append(preset);selectedPreset=preset.id.uuidString;persistPresets()}
    func renamePreset(_ name:String){let name=name.trimmingCharacters(in:.whitespacesAndNewlines);if let i=editablePreset,!name.isEmpty,name.count<=120,presets[i].name != name{checkpoint("rename preset");presets[i].name=name;persistPresets()}}
    func toggleMod(_ id:String){guard !busy,let i=editablePreset else{return};checkpoint("change enabled mods");if let j=presets[i].ids.firstIndex(where:{modKey(inventory?.resolvedWorkshopReference($0) ?? $0)==modKey(id)}){presets[i].ids.remove(at:j)}else{presets[i].ids.append(id)};persistPresets()}
    func moveMod(_ id:String,offset:Int){guard !busy,let i=editablePreset,let j=presets[i].ids.firstIndex(where:{modKey(inventory?.resolvedWorkshopReference($0) ?? $0)==modKey(id)}),presets[i].ids.indices.contains(j+offset) else{return};checkpoint("change load order");presets[i].ids.swapAt(j,j+offset);persistPresets()}
    func removePreset(){guard !busy,let i=editablePreset else{return};checkpoint("remove preset");presets.remove(at:i);selectedPreset="current";persistPresets()}
    func updateAnnotation(_ id:String,_ value:ModAnnotation) {
        guard let key=presetKey,!busy else{return}
        annotations[modKey(id)]=value
        if let data=try? JSONEncoder().encode(annotations){UserDefaults.standard.set(data,forKey:key+".annotations")}
    }
    func exportPreset(){
        guard let selection=selectedMods else{return}
        let panel=NSSavePanel();panel.allowedContentTypes=[.json];panel.nameFieldStringValue="XCOM2-Mod-Profile.json"
        panel.message="Export the profile name and ordered mod identifiers. Your paths, saves and personal notes are not included."
        guard panel.runModal() == .OK,let url=panel.url else{return}
        do{let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys];try encoder.encode(SharedModPreset(name:presetName,ids:editablePreset.map{presets[$0].ids} ?? selection.ids)).write(to:url,options:.atomic);modNotice="Profile exported."}catch{modNotice=error.localizedDescription}
    }
    func importPreset(){
        guard !busy,inventory != nil else{return}
        let panel=NSOpenPanel();panel.allowedContentTypes=[.json];panel.allowsMultipleSelection=false;panel.canChooseDirectories=false
        panel.message="Import a launcher profile as a new preset. Installed mods and original saves stay untouched."
        guard panel.runModal() == .OK,let url=panel.url else{return}
        do{
            guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=1024*1024 else{try fail("Profile file is too large.")}
            let shared=try SharedModPreset.decode(Data(contentsOf:url))
            pendingImport=shared
        }catch{modNotice=error.localizedDescription}
    }
    func acceptImportedPreset(_ shared:SharedModPreset) {
        guard !busy,inventory != nil,pendingImport?.id==shared.id else{return}
        checkpoint("import preset")
        let p=ModPreset(id:UUID(),name:shared.name,ids:shared.ids);presets.append(p);selectedPreset=p.id.uuidString;persistPresets()
        modNotice="Imported "+shared.name+". "+String(inventory.map{$0.missing($0.resolveWorkshopReferences(shared.ids)).count} ?? 0)+" missing or ambiguous mods."
        pendingImport=nil
    }

    func acceptWorkshopCollection(_ collection:WorkshopCollection) {
        guard !busy,let inventory else{return}
        let ids=collection.mods.map{workshopReference($0.id)}
        guard !ids.isEmpty,ids.allSatisfy(validModID) else{return}
        checkpoint("import Workshop collection")
        let titles=Dictionary(uniqueKeysWithValues:collection.mods.map{(workshopReference($0.id),$0.title)})
        let preset=ModPreset(id:UUID(),name:collection.name,ids:ids,workshopTitles:titles)
        presets.append(preset);selectedPreset=preset.id.uuidString;persistPresets()
        modNotice="Imported "+collection.name+". "+String(inventory.missing(inventory.resolveWorkshopReferences(ids)).count)+" missing or ambiguous mods."
    }
    func workshopTitle(_ id:String)->String {editablePreset.flatMap{presets[$0].workshopTitles?[id]} ?? id}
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
        let selected=playChoice,skip=skipIntro,hud=showMetalHUD,gameMode=preferGameMode,screen=displayForLaunch(privateProfile:true)
        token=CancellationFlag();let flag=token
        busy=true;cancelled=false;stage="playPreparing";status="Checking your installation…"
        Task.detached(priority:.userInitiated){[self] in
            do {
                let (profile,run,log,renderer,displaySession)=try PlayEngine.launch(inputs,choice:selected,mods:selection,expectedPrior:ModSelection(ids:existing),skipIntro:skip,showMetalHUD:hud,preferGameMode:gameMode,display:screen,cancel:flag,progress:{message in
                    Task{@MainActor in if !self.cancelled{self.status=message}}
                })
                await MainActor.run {
                    self.playProfile=profile;self.playLog=log
                    self.stage="playing";self.status="XCOM 2 is running. Your progress is saved in the private play profile."
                }
                let result=try run.waitForExit();try renderer.settle();try displaySession.settle();withExtendedLifetime(run){}
                let diagnostic = run.sessionDiagnostics.flatMap{try? String(contentsOf:$0,encoding:.utf8)}?.trimmingCharacters(in:.whitespacesAndNewlines)
                let original=try hashFile(inputs.binary)
                await MainActor.run{
                    self.busy=false;self.stage="launcher"
                    self.status=original==verifiedOriginal ? (result==0 ? "Game closed. Private progress retained.":(diagnostic.flatMap{$0.isEmpty ? nil:String($0.prefix(400))} ?? "Game closed with exit status "+String(result)+". See launch log.")):"Original game changed externally. Stop and verify the installation."
                }
            } catch {
                await MainActor.run{self.busy=false;self.stage="launcher";self.status=error.localizedDescription}
            }
        }
    }
    func showBenchmark(){
        guard !busy else{return}
        if allocatedFolder != nil || automaticResult != nil || !measurements.isEmpty {
            if automaticResult != nil {stage="autoComplete";status="Previous automatic benchmark result."}
            else if measurements.values.filter(\.complete).count==2 {stage="complete";status="Previous matched benchmark result."}
            else {stage="error";status="Previous test copies are retained. Review or remove them before another run."}
            return
        }
        if save==nil{refreshSaves()};stage="setup";status="Compare the stock and optimised game using the same save."
    }
    func showLauncher(){guard !busy else{return};stage="launcher";status="Ready to play."}
    func revealProfile(){if let p=playProfile{NSWorkspace.shared.activateFileViewerSelecting([p.root])}}
    func revealLog(){if let p=playLog{NSWorkspace.shared.activateFileViewerSelecting([p])}}
    func runAutomaticQualification(readOnlyDiagnostic:Bool=false,manualObservation:Bool=false){
        guard !busy,allocatedFolder==nil,let game,let save,let destination,let selection=selectedMods,let inventory,inventory.missing(selection.ids).isEmpty else{return}
        let inputs=Inputs(game:game,support:support,save:save,destination:destination)
        let selected=benchmarkChoice,skip=skipIntro,screen=displayForLaunch(privateProfile:false),reverseOrder=reverse
        token=CancellationFlag();let flag=token
        busy=true;cancelled=false;allocatedFolder=nil;stage="autoQualifying";automaticResult=nil;measurements=[:];status=manualObservation ? "Preparing a single private Stock observation. Load its only copied save, wait for the tactical view and quit normally." : "Preparing matched private copies for experimental engine qualification…"
        Task.detached(priority:.userInitiated){[self] in
            do {
                let session=try BenchmarkEngine.prepare(inputs,compare:selected,mods:selection,skipIntro:skip,display:screen,automaticQualification:true,readOnlyDiagnostic:readOnlyDiagnostic,manualObservation:manualObservation,cancel:flag,allocated:{root in Task{@MainActor in self.allocatedFolder=root}},progress:{message in Task{@MainActor in if !self.cancelled{self.status=message}}})
                await MainActor.run{self.session=session;self.allocatedFolder=session.directory;self.enabledModCount=session.mods}
                let result=try BenchmarkEngine.qualifyPair(session,compare:selected,reverse:reverseOrder,cancel:flag,progress:{message in Task{@MainActor in if !self.cancelled{self.status=message}}})
                await MainActor.run{
                    self.automaticResult=result;self.busy=false;self.stage=self.cancelled ? "cancelled":"autoComplete"
                    self.status=self.cancelled ? "Cancelled. Private diagnostics retained.":manualObservation ? "Manual Stock diagnostic finished. No comparative benchmark result.":readOnlyDiagnostic ? "Read-only diagnostic finished. No benchmark result.":result.comparable ? "Matched engine qualification completed.":"Automatic qualification incomplete. No comparative performance result."
                }
            } catch {await MainActor.run{self.busy=false;self.stage=self.cancelled ? "cancelled":"error";self.status=error.localizedDescription}}
        }
    }
    func prepare(){
        guard !busy,allocatedFolder==nil,let game,let save,let destination else{return}
        let inputs=Inputs(game:game,support:support,save:save,destination:destination)
        guard let selection=selectedMods,let inventory,inventory.missing(selection.ids).isEmpty else{status="Select a valid mod preset before benchmarking.";return}
        let selected=benchmarkChoice,skip=skipIntro,screen=displayForLaunch(privateProfile:false)
        token=CancellationFlag();let flag=token
        busy=true;cancelled=false;allocatedFolder=nil;stage="preparing";status="Verifying your installation…";measurements=[:];automaticResult=nil
        Task.detached(priority:.userInitiated){ [self] in
            do {
                let result=try BenchmarkEngine.prepare(inputs,compare:selected,mods:selection,skipIntro:skip,display:screen,cancel:flag,allocated:{ root in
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
    func cancel(){let automatic=stage=="autoQualifying";token.cancel();cancelled=true;stage=busy ? "cancelPending":"cancelled";status=busy ? (session?.manualObservation == true ? "Manual diagnostic cancelled. Quit the private game normally." : automatic ? "Cancelling the exact private automatic trial. No action required.":"Stopping after the current operation. If XCOM is open, quit normally."):"Cancelled. No original files changed."}
    func cleanup(){
        guard !busy,let root=allocatedFolder,let destination else{return}
        do{try BenchmarkEngine.cleanupOwned(root,destination:destination);self.session=nil;self.allocatedFolder=nil;status="Private test copies removed."}
        catch{status=error.localizedDescription}
    }
    func reset(){
        guard !busy,allocatedFolder==nil else{return}
        if automaticResult != nil || !measurements.isEmpty {
            let finishedReport=report();if previousReports.last != finishedReport{previousReports.append(finishedReport)}
        }
        cancelled=false;measurements=[:];automaticResult=nil;stage="setup";status="Ready for a new benchmark. Confirm the save and profile."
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
        if let automaticResult {return automaticResult.reportText}
        var result=["XCOM 2: War of the Chosen — performance launcher","Feral 1.3.2 / supported Steam executable","Run order: "+order.joined(separator:" then "),"Private local benchmark. No campaign name, user path or mod identity exported.","Enabled mods: "+String(enabledModCount),"Skip intro videos: "+((session?.skipIntro ?? skipIntro) ? "On":"Off"),"Identical starting config and shader cache; OS cache warmth uncontrolled.","Timings marked by the player include task-switching and reaction time.",""]
        for name in order {
            if let m=measurements[name]{result += [name,"Main menu: "+seconds(m.menu),"Tactical ready: "+seconds(m.tactical),"Engine map: "+seconds(m.map),"Loading movie: "+seconds(m.movie),""]}
        }
        result += ["Main menu: "+compare(\.menu),"Tactical: "+compare(\.tactical),"Samples: "+String(measurements.values.filter(\.complete).count)+" completed runs (one per profile).","FPS unavailable: no matched presentation telemetry.","Repeat in reverse order and compare consistency before claiming performance gains."]
        return result.joined(separator:"\n")
    }
    func export(previousOnly:Bool=false){
        let panel=NSSavePanel();panel.allowedContentTypes=[.plainText];panel.nameFieldStringValue="XCOM2-Benchmark.txt"
        if panel.runModal() == .OK,let u=panel.url{
            let reports=previousOnly ? previousReports : previousReports+[report()]
            do{try reports.joined(separator:"\n\n--- New run ---\n\n").write(to:u,atomically:true,encoding:.utf8)}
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
enum LauncherPane:String,CaseIterable,Identifiable {
    case launcher="Launcher",mods="Mod Manager",benchmark="Benchmark"
    var id:Self{self}
    var icon:String {
        switch self {case .launcher:"gamecontroller";case .mods:"square.stack.3d.up";case .benchmark:"chart.bar.xaxis"}
    }
}
struct MainView:View {
    @ObservedObject var m:Model
    @State private var pane:LauncherPane = .launcher
    @State private var launcherStatus="Ready to play."
    @State private var benchmarkStage:String?
    @State private var benchmarkStatus=""
    @State private var modSortOrder=[KeyPathComparator(\ModRow.title)]
    func selectPane(_ selected:LauncherPane) {
        guard selected != pane,!m.busy else{return}
        if pane == .benchmark {benchmarkStage=m.stage;benchmarkStatus=m.status}
        else {launcherStatus=m.status}
        pane=selected
        if selected == .benchmark {
            if let benchmarkStage {m.stage=benchmarkStage;m.status=benchmarkStatus}
            else {m.showBenchmark()}
        } else {
            m.stage="launcher";m.status=launcherStatus
        }
    }
    @State private var preview=false
    @State private var confirmCleanup=false
    @State private var confirmRetry=false
    @State private var confirmAutomatic=false
    @State private var confirmReadOnly=false
    @State private var confirmManualObservation=false
    @State private var settings=false
    var body:some View {
        Group {
            if pane == .mods {
                ModsView(m:m,sortOrder:$modSortOrder)
            } else {
              ScrollView {
                VStack(alignment:.leading,spacing:18) {
                  if pane == .launcher {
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
            }
            Divider()
            }
            if pane == .launcher {
                VStack(alignment:.leading,spacing:12) {
                    Form {
                        Section("Performance profile") {
                            Picker("Game profile",selection:$m.playChoice) {ForEach(GameProfile.allCases){Text($0.rawValue).tag($0)}}
                                .pickerStyle(.segmented).labelsHidden().disabled(m.busy || m.profileChecking)
                            Text(m.playChoice.summary).font(.subheadline).foregroundStyle(.secondary)
                            if m.profileChecking {Label("Checking compatibility…",systemImage:"clock").font(.caption).foregroundStyle(.secondary)}
                            else if !m.metalAvailable {Text("Optimised Metal requires a supported Apple-silicon installation.").font(.caption).foregroundStyle(.secondary)}
                        }
                        Section("Launch options") {
                            Picker("Display",selection:$m.screenUUID){
                                Text("Game’s current display").tag("")
                                ForEach(m.screenChoices){screen in Text(screen.name+" ("+String(screen.width)+" × "+String(screen.height)+")"+(screen.primary ? " · Primary":"")).tag(screen.id)}
                                if !m.screenUUID.isEmpty && !m.screenChoices.contains(where:{$0.id==m.screenUUID}) {Text("Disconnected display (primary fallback)").tag(m.screenUUID)}
                            }.disabled(m.busy)
                            if !m.screenUUID.isEmpty && !m.screenChoices.contains(where:{$0.id==m.screenUUID}) {Text(m.activeDisplayLabel).font(.caption).foregroundStyle(.secondary)}
                            Toggle("Skip intro videos",isOn:$m.skipIntro).disabled(m.busy)
                            Toggle("Use macOS Game Mode",isOn:$m.preferGameMode).disabled(m.busy || m.playChoice != .metal || !m.metalAvailable || !supportsGameModeSession())
                                .help("Launch the private Metal game through a separate sandboxed macOS game session. Game Mode requires full-screen gameplay.")
                            Toggle("Show Metal HUD",isOn:$m.showMetalHUD).disabled(m.busy || m.playChoice != .metal || !m.metalAvailable)
                                .help("Show Apple's real-time graphics overlay for the Optimised Metal game only.")
                        }
                    }.formStyle(.grouped).frame(minHeight:300,idealHeight:330,maxHeight:380)
                    if m.game==nil {HStack{Label("Game not detected",systemImage:"exclamationmark.triangle").foregroundStyle(.orange);Spacer();Button("Choose installed game…"){m.select("game")}}}
                    HStack {
                        VStack(alignment:.leading,spacing:3) {
                            Label(m.presetName+" · "+String(m.selectedMods?.ids.count ?? 0)+" enabled",systemImage:"square.stack.3d.up").font(.subheadline)
                            Text(m.playStorageSummary).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if m.stage=="playPreparing" {Button("Cancel"){m.cancel()}}
                        Button {m.beginPlay()} label:{Label("Play XCOM 2",systemImage:"play.fill")}
                            .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                            .disabled(m.busy || m.profileChecking || m.game==nil || (m.playChoice == .metal && !m.metalAvailable))
                    }
                    if m.busy || m.status != "Ready to play." {
                        HStack(alignment:.top){if m.busy{ProgressView().controlSize(.small)};Text(m.status).font(.subheadline).fixedSize(horizontal:false,vertical:true).textSelection(.enabled);Spacer()}
                    }
                    HStack {
                        Text("Private play saves · original Steam saves untouched").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if m.playLog != nil {Button("Launch log"){m.revealLog()}.buttonStyle(.link)}
                    }
                }
            } else {
                HStack {
                    Text("Performance benchmark").font(.headline)
                    Spacer()
                    // Launcher remains available in the shared toolbar when idle.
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
                        Text("Both runs use the selected display from the launcher.").font(.caption).foregroundStyle(.secondary)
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
                            Button("Run automatic benchmark…"){confirmAutomatic=true}.disabled(!m.ready || !m.storageReady)
                            Button("Observe Stock save load…"){confirmManualObservation=true}.disabled(!m.ready || !m.storageReady)
                            Button("Diagnostics…"){confirmReadOnly=true}.disabled(!m.ready || !m.storageReady)
                        }
                        if preview{BenchmarkTable(model:m)}
                        if let previous=m.previousReports.last {
                            DisclosureGroup("Previous result"){Text(previous).font(.caption).textSelection(.enabled);Button("Save previous reports…"){m.export(previousOnly:true)}}
                        }
                        Text("Automatic benchmark uses the original game’s Load button and selected-save handler. Two private copies expose only the selected campaign save. It stops without a result if any required engine event or clean quit is missing.").font(.caption).foregroundStyle(.secondary)
                        Text("Two separate private copies start with identical game settings, save and shader cache. The stock profile is compared against the resource-loading patch.").font(.caption).foregroundStyle(.secondary)
                    }
                case "preparing","starting":Text("Preparing and verifying private copies…")
                case "autoQualifying":
                    Text(m.session?.manualObservation == true ? "Private Stock observation: open the only copied save, wait for tactical view, then quit normally." : "Automatic engine qualification is running. No interaction with the game is required.").foregroundStyle(.secondary)
                    Text("Each trial is bounded. Failed or cancelled runs retain private diagnostics and do not produce a comparison.").font(.caption).foregroundStyle(.secondary)
                case "autoComplete":
                    if let result=m.automaticResult {AutomaticQualificationTable(result:result);Button("Save benchmark report…"){m.export()}}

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
                    if m.allocatedFolder != nil && !m.busy && ["complete","autoComplete","cancelled","error"].contains(m.stage) {Button("Remove test copies…"){confirmCleanup=true}}
                    if !m.busy && ["complete","autoComplete","cancelled","error"].contains(m.stage) {
                        Button("Run Again…"){if m.allocatedFolder != nil{confirmRetry=true}else{m.reset()}}.buttonStyle(.borderedProminent)
                    }
                    Spacer()
                    if !["setup","complete","autoComplete","cancelled","error"].contains(m.stage){Button("Cancel benchmark"){m.cancel()}}
                }
            }
                }.padding(24).frame(maxWidth:800)
                .frame(maxWidth:.infinity,alignment:.top)
              }
              .defaultScrollAnchor(.top)
            }
        }.frame(minWidth:790,minHeight:520).toolbar {
            ToolbarItem(placement:.principal){
                Picker("Section",selection:Binding(get:{pane},set:{selectPane($0)})){
                    ForEach(LauncherPane.allCases){section in
                        Label(section.rawValue,systemImage:section.icon).labelStyle(.titleAndIcon).tag(section)
                    }
                }.pickerStyle(.segmented).labelsHidden().controlSize(.large)
                    .accessibilityLabel("Launcher section").disabled(m.busy)
            }
            ToolbarItem(placement:.primaryAction){
                Button {settings=true} label:{Label("Settings",systemImage:"gearshape")}.disabled(m.busy || m.allocatedFolder != nil).help(m.allocatedFolder == nil ? "Game and private profile locations":"Remove private benchmark copies before changing locations")
            }
        }.onAppear{m.applyLocalIcon()}.onReceive(NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification)){_ in m.reloadScreens()}
            .sheet(isPresented:$settings) {
                VStack(alignment:.leading,spacing:16) {
                    Text("Launcher settings").font(.title2.weight(.semibold))
                    row("Game",m.game?.lastPathComponent ?? "Not detected"){m.select("game")}
                    row("Save folder",m.support.lastPathComponent){m.select("support")}
                    row("Play location",m.playDestination.lastPathComponent){m.select("playDestination")}
                    Button("Use existing profile…"){m.select("existingPlay")}
                    if m.playProfile != nil {Button("Show play profile in Finder"){m.revealProfile()}}
                    Text(m.playStorageSummary).font(.caption).foregroundStyle(.secondary)
                    row("Benchmark location",m.destination?.lastPathComponent ?? "Choose"){m.select("destination")}
                    Text("Choose a writable local APFS folder outside the original game and Steam files. New Play profiles require a minimum 20 GiB (or actual copy size plus 10 GiB), and 40 GiB internal. Benchmark copies still require 150 GiB and 40 GiB internal. Existing verified Play profiles do not need fresh staging.").font(.caption).foregroundStyle(.secondary)
                    HStack{Spacer();Button("Done"){settings=false}.keyboardShortcut(.defaultAction)}
                }.padding(24).frame(minWidth:570)
            }
            .confirmationDialog("Change mods for this private play profile?",isPresented:$m.confirmModChange,titleVisibility:.visible){Button("Apply preset and play"){m.beginPlay(confirmed:true)};Button("Cancel",role:.cancel){}} message:{Text("Changing enabled mods can make existing campaign saves incompatible. Your original saves and Steam mod subscriptions are untouched. Restore Current installed mods from the organiser before loading an existing campaign if needed.")}
            .confirmationDialog("Run automatic Stock and optimised benchmark?",isPresented:$confirmAutomatic,titleVisibility:.visible){
                Button("Run isolated qualification"){m.runAutomaticQualification()};Button("Cancel",role:.cancel){}
            } message:{Text("The game will open on its selected display and run without mouse input. Two private matched copies are prepared with one selected save; other copied saves are retained outside the private save folder. The second trial runs only if the first reports the exact save, native UI/load events and clean exit. No results are claimed for errors or timeouts.")}
            .confirmationDialog("Observe a normal Stock save load?",isPresented:$confirmManualObservation,titleVisibility:.visible){Button("Start private Stock observation"){m.runAutomaticQualification(manualObservation:true)};Button("Cancel",role:.cancel){}}message:{Text("One isolated Stock copy. Select Load and open its only copied save, wait for tactical view, and quit normally. The passive observer records original callbacks, never drives gameplay. No comparative performance claim.")}
            .confirmationDialog("Run read-only engine diagnostic?",isPresented:$confirmReadOnly,titleVisibility:.visible){Button("Run Stock diagnostic"){m.runAutomaticQualification(readOnlyDiagnostic:true)};Button("Cancel",role:.cancel){}}message:{Text("One isolated Stock copy, up to four minutes, standard launch settings without AutoTest, and a read-only observer. No hook replacement, no mouse input and no performance result. Exit status and events are retained.")}
            .confirmationDialog("Set up another benchmark?",isPresented:$confirmRetry,titleVisibility:.visible) {
                Button("Remove test copies and prepare new run",role:.destructive){m.cleanup();if m.allocatedFolder==nil{m.reset()}}
                Button("Cancel",role:.cancel){}
            } message:{Text("The previous report is retained. Fresh private copies will be prepared only after you confirm the save and profile. Your original game and saves remain untouched.")}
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
    @StateObject private var model=Model()
    var body:some Scene{
        Window("XCOM 2 Performance Launcher",id:"launcher"){MainView(m:model)}
            .windowToolbarStyle(.unified).defaultSize(width:980,height:710).windowResizability(.contentMinSize)
    }
}
@main struct Entry {
    static func main(){
        let args=CommandLine.arguments
        do{
            if args.count==3,args[1]=="--session-monitor" {exit(try runGameSessionMonitor(URL(fileURLWithPath:args[2])))}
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
                print("Installed descriptors: \(inventory.entries.count); enabled mods: \(inventory.enabled.count); missing or ambiguous: \(inventory.missing(inventory.enabled).count). Current preset is byte-exact; vanilla and startup preference verified in memory. No files written.")
                let metadata=inventory.entries.filter{!$0.ambiguous}
                let checks=inventory.checks(inventory.enabled)
                print("Local metadata: \(metadata.filter{$0.details.preview != nil}.count) verified local previews; \(metadata.filter{$0.details.workshopID != nil}.count) verified Workshop links; \(metadata.filter{!$0.details.description.isEmpty}.count) descriptions; \(metadata.reduce(0){$0+$1.details.dependencies.count}) dependency declarations; \(metadata.reduce(0){$0+$1.details.overrides.count}) class overrides; \(checks.count) advisory findings.")
                for kind in Set(checks.map(\.kind)).sorted(){print(kind+": "+String(checks.filter{$0.kind==kind}.count))}
                return
            }
            if args.count==3,args[1]=="--verify-display-preferences" {
                let bytes=try Data(contentsOf:URL(fileURLWithPath:args[2])),current=try selectedDisplayPreference(bytes)
                for index in [0,1] {let changed=try displayPreference(bytes,target:index);guard try selectedDisplayPreference(changed)==index,try displayPreference(changed,target:current)==bytes else{try fail("Display preference round-trip failed.")}}
                print("Actual Feral display preference 0 and 1 set/restore verified byte-exact in memory; other settings unchanged. No files written.");return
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
                    let sessionDir=try createSessionDirectory(profile)
                    let (sessionPolicy,_)=try PlayEngine.isolation(profile,extraProtection:sessionProtections(sessionDir))
                    let log=path(profile.root,"game-"+UUID().uuidString+".log"),metalDir=path(profile.root,"Metal-"+UUID().uuidString)
                    defer{for owned in [sessionDir,sessionPolicy,log,metalDir] {try? fm.removeItem(at:owned)}}
                    try Data().write(to:log,options:.withoutOverwriting);try fm.createDirectory(at:metalDir,withIntermediateDirectories:false)
                    let request=try makeGameSessionRequest(profile,directory:sessionDir,policy:sessionPolicy,log:log,metalLog:metalDir,skipIntro:true,showHUD:true)
                    _=try validateGameSession(request,full:true)
                    print("Owned Game Mode session request, exact protected paths and verified private Metal profile validated. No helper/game launched.")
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

struct ModRow:Identifiable {
    let mod:ModEntry,enabled:Bool,loadOrder:Int
    var id:String{mod.id}
    var title:String{mod.title}
    var source:String{mod.source}
    var typeName:String{mod.type.rawValue}
    var enabledSort:Int{enabled ? 0:1}
}
struct ModRowGroup:Identifiable{let id:String;let rows:[ModRow]}
enum ModManagerPane:String,CaseIterable{case mods="Mods",collections="Collections",checks="Checks",activity="Activity"}
enum ModGrouping:String,CaseIterable{case none="None",type="Type",enabled="Enabled",source="Source"}
struct ModsView:View {
    @ObservedObject var m:Model
    @SceneStorage("modSearch") private var search=""
    @SceneStorage("modGrouping") private var grouping:ModGrouping = .type
    @SceneStorage("modEnabledOnly") private var enabledOnly=false
    @Binding var sortOrder:[KeyPathComparator<ModRow>]
    @State private var rename=""
    @State private var confirmRemove=false
    @State private var managerPane:ModManagerPane = .mods
    @State private var brokenOnly=false
    @State private var detailsOpen=false
    var allChecks:[ModCheck]{m.inventory?.checks(selection) ?? []}
    var selectedEntry:ModEntry?{rows.first{modKey($0.id)==modKey(m.focusedModID ?? "")}?.mod}
    var selection:[String]{m.selectedMods?.ids ?? []}
    var rows:[ModRow]{
        let entries=m.inventory?.entries ?? [],missing=m.inventory?.missing(selection) ?? []
        let represented=Set(entries.map{modKey($0.id)})
        let extras=missing.filter{!represented.contains(modKey($0))}.map{ModEntry(id:$0,title:m.workshopTitle($0),source:"Missing",tags:nil,requiresWotC:nil,version:nil,ambiguous:false,details:ModDetails(workshopID:workshopReferenceID($0)))}
        let order=Dictionary(uniqueKeysWithValues:orderedMods(selection).enumerated().map{(modKey($0.element),$0.offset+1)})
        return (entries+extras).filter{e in
            let key=modKey(e.id),annotation=m.annotations[modKey(e.id)]
            guard (!enabledOnly || order[key] != nil),(!brokenOnly || annotation?.broken==true) else{return false}
            let searchable=[e.title,e.id,e.tags ?? "",e.type.rawValue,e.source,annotation?.labels ?? "",annotation?.note ?? ""].joined(separator:" ")
            return search.isEmpty || searchable.localizedCaseInsensitiveContains(search)
        }.map{e in ModRow(mod:e,enabled:order[modKey(e.id)] != nil,loadOrder:order[modKey(e.id)] ?? Int.max)}.sorted(using:sortOrder)
    }
    var groups:[ModRowGroup]{
        let groups=Dictionary(grouping:rows){row in
            switch grouping{case .none:"";case .type:row.typeName;case .enabled:row.enabled ? "Enabled":"Disabled";case .source:row.source}
        }
        return groups.keys.sorted{a,b in
            if grouping == .enabled{return a=="Enabled" && b != "Enabled"}
            if a==ModType.unknown.rawValue{return false};if b==ModType.unknown.rawValue{return true}
            return a.localizedStandardCompare(b) == .orderedAscending
        }.map{ModRowGroup(id:$0,rows:groups[$0] ?? [])}
    }
    var editable:Bool{m.editablePreset != nil && !m.busy}
    var selectedEnabled:Bool{m.focusedModID.map{id in selection.contains(where:{modKey($0)==modKey(id)})} ?? false}
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            HStack{
                Picker("Preset",selection:Binding(get:{m.selectedPreset},set:{m.choosePreset($0)})){Text("Current installed mods").tag("current");Text("Vanilla / No Mods").tag("vanilla");ForEach(m.presets){Text($0.name).tag($0.id.uuidString)}}.disabled(m.busy)
                if editable && managerPane == .mods {TextField("Preset name",text:$rename).onSubmit{m.renamePreset(rename)};Button("Rename"){m.renamePreset(rename)}}
                Spacer()
                Menu {Button("Import Workshop collection by URL…"){managerPane = .collections};Button("Import profile…"){m.importPreset()};Button("Export profile…"){m.exportPreset()};Divider();Button("Undo last change"){m.undoPreset()}.disabled(m.presetHistory.isEmpty)} label:{Label("Profile actions",systemImage:"ellipsis.circle")}
                .disabled(m.busy || m.inventory==nil)
            }
            Picker("Mod Manager section",selection:$managerPane){ForEach(ModManagerPane.allCases,id:\.self){p in Text(p == .checks ? "Checks ("+String(allChecks.count)+")":p.rawValue).tag(p)}}.pickerStyle(.segmented).labelsHidden()
            if !m.modNotice.isEmpty{Text(m.modNotice).font(.caption).foregroundStyle(.secondary)}
            if managerPane == .collections {
                WorkshopCollectionsPane(m:m){managerPane = .mods}
            } else if managerPane == .checks {
                List(allChecks){issue in
                    HStack(alignment:.top){
                        VStack(alignment:.leading,spacing:3){Text(issue.kind).font(.headline);Text(issue.owner+(issue.related.isEmpty ? "":" · "+issue.related));Text(issue.message).font(.caption).foregroundStyle(.secondary)}
                        Spacer()
                        if let id=issue.fixEnable,editable {Button("Enable"){m.toggleMod(id)}}
                    }
                }
                if allChecks.isEmpty {Text("No issues found in the available local declarations. This is not a complete compatibility guarantee.").foregroundStyle(.secondary)}
                Text("Checks use installed declarations only, not Steam's remote dependency graph. Conflicts and edition notices are advisory.").font(.caption).foregroundStyle(.secondary)
            } else if managerPane == .activity {
                List(Array(m.presetHistory.indices.reversed()),id:\.self){index in Text(m.presetHistory[index].label)}
                HStack {Text("This session · preset operations only").font(.caption).foregroundStyle(.secondary);Spacer();Button("Undo last change"){m.undoPreset()}.disabled(m.presetHistory.isEmpty || m.busy)}
            } else {
            HStack {
                HStack(spacing:6){Image(systemName:"magnifyingglass").foregroundStyle(.secondary);TextField("Search mods or tags",text:$search).textFieldStyle(.plain);if !search.isEmpty{Button{search=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain).accessibilityLabel("Clear search")}}
                    .padding(6).background(.quaternary,in:RoundedRectangle(cornerRadius:6))
                Spacer()
                Button {m.newPreset();rename=m.presetName}label:{Label("New preset",systemImage:"plus")}.disabled(m.busy || m.inventory==nil)
                Button {m.duplicatePreset();rename=m.presetName}label:{Label("Duplicate",systemImage:"plus.square.on.square")}.disabled(m.busy || m.inventory==nil)
                Button(role:.destructive){confirmRemove=true}label:{Label("Remove preset",systemImage:"trash")}.disabled(!editable)
            }
            HStack {
                Picker("Group by",selection:$grouping){ForEach(ModGrouping.allCases,id:\.self){Text($0.rawValue)}}
                Toggle("Enabled only",isOn:$enabledOnly)
                Toggle("Marked broken",isOn:$brokenOnly)
                Spacer()
                Button("Mod details…"){detailsOpen=true}.disabled(selectedEntry==nil)
                Button("Refresh"){m.refreshMods()}.disabled(m.busy)
            }
            if let error=m.modError {Label(error,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)}
            let unresolved=m.inventory?.missing(selection).count ?? 0
            HStack{Text("\(m.inventory?.entries.count ?? 0) installed · \(selection.count) enabled · \(unresolved) missing or ambiguous").font(.subheadline).foregroundStyle(unresolved>0 ? Color.orange:Color.secondary);Spacer();Text("Type from descriptor tags").font(.caption).foregroundStyle(.secondary)}
            Table(of:ModRow.self,selection:$m.focusedModID,sortOrder:$sortOrder){
                TableColumn("Name",value:\.title){row in
                    VStack(alignment:.leading,spacing:2){HStack{Text(row.title).lineLimit(1);if m.annotations[modKey(row.id)]?.broken==true{Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Marked broken")}};if row.mod.ambiguous {Text("Duplicate descriptor").font(.caption).foregroundStyle(.orange)}else if row.mod.source=="Missing"{Text("Not installed").font(.caption).foregroundStyle(.orange)}}
                }.width(min:180,ideal:280)
                TableColumn("Type",value:\.typeName){row in Label(row.typeName,systemImage:row.mod.type.icon).lineLimit(1)}.width(min:105,ideal:165)
                TableColumn("Enabled",value:\.enabledSort){row in
                    Toggle(isOn:Binding(get:{selection.contains(where:{modKey($0)==modKey(row.id)})},set:{_ in m.toggleMod(row.id)})){EmptyView()}.labelsHidden().disabled(!editable).accessibilityLabel("Enable "+row.title)
                }.width(min:65,ideal:75,max:90)
                TableColumn("Source",value:\.source){row in Text(row.source).lineLimit(1)}.width(min:90,ideal:125)
                TableColumn("Load order",value:\.loadOrder){row in Text(row.enabled ? String(row.loadOrder):"—").monospacedDigit()}.width(min:75,ideal:88,max:100)
            } rows:{
                if grouping == .none {ForEach(rows){TableRow($0)}}
                else{ForEach(groups){group in Section(group.id){ForEach(group.rows){TableRow($0)}}}}
            }.frame(minHeight:260)
            HStack{
                Button("Move earlier"){if let id=m.focusedModID{m.moveMod(id,offset:-1);sortOrder=[KeyPathComparator(\ModRow.loadOrder)]}}.disabled(!editable || !selectedEnabled)
                Button("Move later"){if let id=m.focusedModID{m.moveMod(id,offset:1);sortOrder=[KeyPathComparator(\ModRow.loadOrder)]}}.disabled(!editable || !selectedEnabled)
                Spacer()
                Text("Sorting and grouping never change load order.").font(.caption).foregroundStyle(.secondary)
            }
            if !editable {Text("Duplicate a built-in preset to edit it. Current installed mods restores the original enabled order.").font(.caption).foregroundStyle(.secondary)}
            }
            if managerPane != .collections {Text("Presets apply only to private play profiles. Original mods, subscriptions and saves are untouched.").font(.caption).foregroundStyle(.secondary)}
        }.padding(16).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).confirmationDialog("Remove this preset?",isPresented:$confirmRemove,titleVisibility:.visible){Button("Remove preset",role:.destructive){m.removePreset()};Button("Cancel",role:.cancel){}}message:{Text("This only removes the launcher preset, not any installed mods or saves.")}
        .sheet(isPresented:$detailsOpen){if let entry=selectedEntry{ModDetailView(m:m,entry:entry)}}
        .sheet(item:$m.pendingImport){profile in ModImportPreview(m:m,profile:profile)}
        .onAppear{rename=m.presetName}.onChange(of:m.selectedPreset){_,_ in rename=m.presetName}
    }
}
struct ModDetailView:View {
    @ObservedObject var m:Model
    let entry:ModEntry
    @Environment(\.dismiss) private var dismiss
    @State private var annotation=ModAnnotation()
    @State private var workshopImage:NSImage?
    @State private var loadingPreview=false
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            Text(entry.title).font(.title2)
            Text(entry.id).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            HStack{Label(entry.source,systemImage:"shippingbox");Label(entry.type.rawValue,systemImage:entry.type.icon);if let version=entry.version{Text(version)};Spacer();if let id=entry.details.workshopID,let url=URL(string:"https://steamcommunity.com/sharedfiles/filedetails/?id="+id){Link("Steam Workshop",destination:url)}}
            HStack(alignment:.top,spacing:16){
                Group{
                    if let workshopImage {
                        Image(nsImage:workshopImage).resizable().scaledToFit().accessibilityLabel("Installed Workshop preview for "+entry.title)
                    }else if loadingPreview {
                        ProgressView().accessibilityLabel("Loading installed Workshop preview")
                    }else {
                        VStack(spacing:6){Image(systemName:"photo").font(.largeTitle);Text("No local preview").font(.caption)}.foregroundStyle(.secondary).accessibilityElement(children:.combine)
                    }
                }.frame(width:160,height:160).background(.quaternary,in:RoundedRectangle(cornerRadius:8))
                if !entry.details.description.isEmpty{ScrollView{Text(entry.details.description).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)}.frame(minHeight:140,idealHeight:190)}
                else{Spacer()}
            }

            Form{
                TextField("Personal labels",text:$annotation.labels)
                Toggle("Mark as broken",isOn:$annotation.broken)
                TextField("Personal notes",text:$annotation.note,axis:.vertical).lineLimit(3...6)
            }.formStyle(.grouped)
            HStack{Spacer();Button("Cancel",role:.cancel){dismiss()};Button("Save"){m.updateAnnotation(entry.id,annotation);dismiss()}.keyboardShortcut(.defaultAction).disabled(m.busy || annotation.labels.count>500 || annotation.note.count>4000)}
        }.padding(24).frame(minWidth:620,minHeight:440).onAppear{annotation=m.annotations[modKey(entry.id)] ?? ModAnnotation()}
            .task(id:entry.id){
                workshopImage=nil
                guard let preview=entry.details.preview else{loadingPreview=false;return}
                loadingPreview=true
                let image=await Task.detached(priority:.utility){readModPreview(preview)}.value
                guard !Task.isCancelled else{return}
                workshopImage=image.map{NSImage(cgImage:$0,size:.zero)}
                loadingPreview=false
            }
    }
}
private func readModPreview(_ reference:ModPreviewReference)->CGImage? {
    guard let url=verifiedPreviewURL(reference) else{return nil}
    let descriptor=Darwin.open(url.path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC)
    guard descriptor>=0 else{return nil}
    let handle=FileHandle(fileDescriptor:descriptor,closeOnDealloc:true);defer{try? handle.close()}
    var statBuffer=stat()
    guard fstat(descriptor,&statBuffer)==0,(statBuffer.st_mode & mode_t(S_IFMT))==mode_t(S_IFREG),statBuffer.st_size>0,statBuffer.st_size<=Int64(modPreviewLimit),
          let data=try? handle.read(upToCount:Int(statBuffer.st_size)+1),data.count==Int(statBuffer.st_size),
          let imageSource=CGImageSourceCreateWithData(data as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),
          let properties=CGImageSourceCopyPropertiesAtIndex(imageSource,0,nil) as? [CFString:Any],
          let width=properties[kCGImagePropertyPixelWidth] as? Int,let height=properties[kCGImagePropertyPixelHeight] as? Int,
          width>0,height>0,width<=16384,height<=16384,width*height<=64*1024*1024 else{return nil}
    return CGImageSourceCreateThumbnailAtIndex(imageSource,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:512,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceShouldCacheImmediately:true] as CFDictionary)
}


struct ModImportPreview:View {
    @ObservedObject var m:Model
    let profile:SharedModPreset
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            Text("Import mod profile").font(.title2)
            Text(profile.name).font(.headline)
            if let inventory=m.inventory {
                let review=ModImportReview(profile:profile,inventory:inventory)
                Text("\(review.rows.count) ordered mods · \(review.rows.filter(\.unresolved).count) missing or ambiguous").foregroundStyle(.secondary)
                List(review.rows){row in
                    HStack{Text(String(row.order)).monospacedDigit().foregroundStyle(.secondary).frame(width:32,alignment:.trailing)
                        VStack(alignment:.leading){Text(row.title);if row.title != row.modID{Text(row.modID).font(.caption).foregroundStyle(.secondary)}}
                        Spacer()
                        if row.unresolved{Label("Missing or ambiguous",systemImage:"exclamationmark.triangle").foregroundStyle(.orange).font(.caption)}
                    }
                }.frame(minHeight:180)
                if !review.checks.isEmpty {
                    Text("Local compatibility checks").font(.headline)
                    ScrollView {VStack(alignment:.leading){ForEach(review.checks){issue in Text(issue.kind+": "+issue.owner+(issue.related.isEmpty ? "":" · "+issue.related)).font(.caption).frame(maxWidth:.infinity,alignment:.leading)}}}.frame(maxHeight:110)
                }
            }
            Text("Profiles contain ordered mod identifiers, not mod files or frozen Workshop versions. Import does not change your existing presets, installed mods or saves.").font(.caption).foregroundStyle(.secondary)
            HStack{Spacer();Button("Cancel",role:.cancel){m.pendingImport=nil};Button("Import as new preset"){m.acceptImportedPreset(profile)}.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(m.busy || m.inventory==nil)}
        }.padding(24).frame(minWidth:600,minHeight:430)
    }
}


struct AutomaticQualificationTable:View {
    let result:AutomaticPairResult
    func seconds(_ number:Double?)->String{number.map{String(format:"%.2f s",$0)} ?? "Not reported"}
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            Text(result.comparable ? "Matched engine qualification":"Qualification incomplete").font(.headline)
            ForEach(result.order,id:\.self) { profile in
                if let trial=result.trials[profile] {
                    GroupBox(profile){
                        VStack(alignment:.leading,spacing:5){
                            Text(trial.diagnosticOnly ? "Diagnostic · not a benchmark":trial.evidenceComplete ? "Required engine evidence confirmed":"Not qualified · no performance claim")
                            Text(trial.termination+" · "+seconds(trial.duration)).font(.caption).foregroundStyle(.secondary)
                            Text("Observer: "+(trial.telemetry.count("manual_native_tables_verified_v1")==1 ? "Passive native validation":trial.telemetry.count("native_tables_readonly")==1 ? "Read-only validation":(trial.telemetry.count("native_tables_verified")==1 || trial.telemetry.count("driver_native_tables_verified")==1 || trial.telemetry.count("driver_native_tables_verified_v3")==1 || trial.telemetry.count("driver_native_tables_verified_v4")==1 || trial.telemetry.count("driver_native_tables_verified_v5")==1) ? "Native table validation":"Not confirmed")).font(.caption)
                            Text("Engine startup flag: "+seconds(trial.telemetry.engineStartupSeconds))
                            Text("Verified shell Load readiness: "+seconds(trial.telemetry.shellInitialisedSeconds))
                            Text("Exact save dispatched: "+(trial.telemetry.exactDirectDispatch ? "Yes":"Not confirmed"))
                            Text("Original selected-save read and callback: "+((trial.telemetry.count("driver_manager_exact_read_complete")==1 && trial.telemetry.count("driver_original_callback_success")==1) ? "Confirmed":"Not confirmed"))
                            Text("Tactical load and HUD initialisation: "+seconds(trial.telemetry.loadToTacticalUISeconds))
                            if trial.diagnosticOnly,trial.endedNormally,trial.status==0,trial.snapshot.cleanlyClosed,let duration=trial.telemetry.manualNativeLoadToHUDSeconds {Text("Observed exact native load to HUD: "+seconds(duration))}
                            Text("Engine map component: "+seconds(trial.snapshot.mapSeconds))
                            Text("Loading movie component: "+seconds(trial.snapshot.loadingMovieSeconds))
                            Text("Normal engine exit: "+(trial.endedNormally && trial.status==0 && trial.snapshot.cleanlyClosed ? "Confirmed":"Not confirmed")).font(.caption)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }
                }else{Text(profile+": Not run because the preceding qualification was incomplete.").foregroundStyle(.secondary)}
            }
            if result.comparable,let stock=result.trials[GameProfile.stock.rawValue],let other=result.order.first(where:{$0 != GameProfile.stock.rawValue}),let optimized=result.trials[other] {
                if let a=stock.telemetry.loadToTacticalUISeconds,let b=optimized.telemetry.loadToTacticalUISeconds,a>0 {
                    Text(String(format:"Tactical UI/engine completion: %.2f s %@ (%.1f%%)",abs(a-b),b<a ? "faster":"slower",100*abs(a-b)/a)).font(.subheadline.weight(.semibold))
                }
            }
            Text("Engine/UI callbacks are not visual frame presentation or verified player input. Direct benchmark launch does not request macOS Game Mode. FPS unavailable. One sample per profile; OS cache warmth uncontrolled.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// Each row has a stable UI identity distinct from its canonical Steam ID;
// featured collections may also occur in the weekly ranking.
struct WorkshopCollectionRow:Identifiable {
    let id:String
    let item:WorkshopItem
    let rank:Int?
    let caption:String
    var title:String{item.title}
}
struct WorkshopCollectionGroup:Identifiable {
    let id:String
    let title:String
    let rows:[WorkshopCollectionRow]
}
private struct WorkshopArtwork:View {
    let item:WorkshopItem
    let size:CGSize
    var body:some View {
        Group {
            if let url=item.previewURL {
                AsyncImage(url:url){phase in
                    if let image=phase.image {image.resizable().scaledToFill()}
                    else if phase.error != nil {placeholder}
                    else {ProgressView().controlSize(.small)}
                }
            }else{placeholder}
        }.frame(width:size.width,height:size.height)
         .background(.quaternary,in:RoundedRectangle(cornerRadius:5))
         .clipped().clipShape(RoundedRectangle(cornerRadius:5))
         .accessibilityLabel("Steam Workshop preview for "+item.title)
    }
    private var placeholder:some View {Image(systemName:"photo").foregroundStyle(.secondary)}
}
struct WorkshopCollectionsPane:View {
    @ObservedObject var m:Model
    var imported:()->Void
    @AppStorage("workshopSuggestionsCacheV3") private var cache=Data()
    @AppStorage("featuredWorkshopCollectionID") private var featuredCollection="2087712576"
    @State private var suggestions:WorkshopSuggestions?
    @State private var selectedKey:String?="recommended:2165341111"
    @State private var search=""
    @State private var experience:WorkshopExperience?
    @State private var input=""
    @State private var inputError:String?
    @State private var importedRow:WorkshopCollectionRow?
    @State private var selected:WorkshopCollection?
    @State private var loaded=[String:WorkshopCollection]()
    @State private var detailError:String?
    @State private var rankingError:String?
    @State private var fetchingDetail=false
    @State private var fetchingRanking=false
    @State private var refreshTask:Task<Void,Never>?
    @State private var detailReload=0
    private var core:WorkshopCollectionRow {
        .init(id:"recommended:2165341111",item:WorkshopItem(id:"2165341111",title:"[WOTC] Core Collection",experience:.vanilla,difficulty:.unchanged,evidence:"Fixes, interface and quality of life",preview:"https://images.steamusercontent.com/ugc/1342586528570090205/925213DCEEC1BC95678508DF0D8CCD86E41210E4/"),rank:nil,caption:"Iridar · Recommended starting point")
    }
    private var featured:WorkshopCollectionRow?{
        guard let id=collectionID(featuredCollection) else{return nil}
        let item=id=="2087712576" ? WorkshopItem(id:id,title:"XCOM 2 Nightmare Mode 2.0",experience:.hardcore,difficulty:.harder,evidence:"Creator advertises increased challenge",preview:"https://images.steamusercontent.com/ugc/2030602392609444938/188216EF9798AD451EABAA5C9AD34698658F2DF0/") : WorkshopItem(id:id,title:"Featured Workshop collection")
        return .init(id:"featured:"+id,item:item,rank:nil,caption:id=="2087712576" ? "ErikVeland · Featured":"Featured")
    }
    private var groups:[WorkshopCollectionGroup] {
        var result=[WorkshopCollectionGroup(id:"featured",title:"Recommended",rows:[core]+(featured.map{[$0]} ?? []))]
        if let importedRow{result.append(.init(id:"import",title:"From URL",rows:[importedRow]))}
        if let suggestions{
            for experience in WorkshopExperience.allCases{
                let rows=suggestions.items.enumerated().filter{($0.element.experience ?? .mixed)==experience}.map{index,item in
                    WorkshopCollectionRow(id:"ranked:"+item.id,item:item,rank:index+1,caption:(item.difficulty ?? .unknown).rawValue)
                }
                if !rows.isEmpty{result.append(.init(id:"ranked:"+experience.rawValue,title:experience.rawValue,rows:rows))}
            }
        }
        return result
    }
    private var visibleGroups:[WorkshopCollectionGroup]{
        return groups.compactMap{group in
            let filtered=group.rows.filter{row in
                (experience==nil || (row.item.experience ?? .mixed)==experience) &&
                (search.isEmpty || [group.title,row.title,row.caption,row.item.id,row.item.evidence ?? ""].joined(separator:" ").localizedCaseInsensitiveContains(search))
            }
            return filtered.isEmpty ? nil:.init(id:group.id,title:group.title,rows:filtered)
        }
    }
    private var currentRow:WorkshopCollectionRow?{groups.flatMap(\.rows).first{$0.id==selectedKey}}
    private var currentCollection:WorkshopCollection?{selected?.item.id==currentRow?.item.id ? selected:nil}
    private var detailKey:String{(currentRow?.item.id ?? "")+"#"+String(detailReload)}
    private func openURL(){
        guard let id=collectionID(input) else{inputError="Enter a public Steam Community collection URL or numeric Workshop ID.";return}
        inputError=nil;search="";experience=nil
        if let row=groups.flatMap(\.rows).first(where:{$0.item.id==id}){selectedKey=row.id}
        else{let row=WorkshopCollectionRow(id:"import:"+id,item:WorkshopItem(id:id,title:"Workshop collection "+id),rank:nil,caption:"Imported by URL");importedRow=row;selectedKey=row.id}
        input="";detailReload+=1
    }
    private func reconcileVisibleSelection(){
        let visible=visibleGroups.flatMap(\.rows)
        if !visible.contains(where:{$0.id==selectedKey}){selectedKey=visible.first?.id}
    }
    private func refresh(){
        guard !fetchingRanking else{return}
        fetchingRanking=true;rankingError=nil
        refreshTask=Task{@MainActor in
            defer{fetchingRanking=false}
            do{
                let result=try await SteamWorkshopClient().suggested()
                try Task.checkCancellation()
                suggestions=result;cache=try JSONEncoder().encode(result)
                if currentRow==nil{selectedKey=core.id}
            }catch is CancellationError{}catch{rankingError=error.localizedDescription}
        }
    }
    @MainActor private func loadSelection()async{
        selected=nil;detailError=nil;fetchingDetail=false
        guard let row=currentRow else{return}
        if let retained=loaded[row.item.id]{selected=retained;return}
        fetchingDetail=true
        defer{if currentRow?.item.id==row.item.id{fetchingDetail=false}}
        do{
            try await Task.sleep(for:.milliseconds(220))
            let result=try await SteamWorkshopClient().load(row.item.id)
            try Task.checkCancellation()
            guard currentRow?.item.id==row.item.id else{return}
            if loaded.count>=6{loaded.removeAll(keepingCapacity:true)}
            loaded[row.item.id]=result;selected=result
            if importedRow?.item.id==result.item.id{importedRow=WorkshopCollectionRow(id:row.id,item:result.item,rank:nil,caption:"Imported by URL")}
        }catch is CancellationError{}catch{
            guard !Task.isCancelled,currentRow?.item.id==row.item.id else{return}
            detailError=error.localizedDescription
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            HStack(spacing:8){
                TextField("Steam Workshop collection URL or ID",text:$input).textFieldStyle(.roundedBorder).onSubmit(openURL)
                Button("Preview collection",action:openURL).disabled(input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }.accessibilityElement(children:.contain)
            if let inputError{Label(inputError,systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(.orange)}
            HSplitView {
                sidebar.frame(minWidth:245,idealWidth:330,maxWidth:500,maxHeight:.infinity)
                detail.frame(minWidth:350,maxWidth:.infinity,maxHeight:.infinity)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
         .onChange(of:input){_,_ in inputError=nil}
         .onChange(of:search){_,_ in reconcileVisibleSelection()}
         .onChange(of:experience){_,_ in reconcileVisibleSelection()}
         .onAppear{
            if let result=try? JSONDecoder().decode(WorkshopSuggestions.self,from:cache),result.items.count==10,result.items.allSatisfy({safeWorkshopID($0.id)==$0.id}){suggestions=result}
            if suggestions==nil{refresh()}
        }.task(id:detailKey){await loadSelection()}
         .onDisappear{refreshTask?.cancel()}
    }
    private var sidebar:some View {
        VStack(alignment:.leading,spacing:8){
            HStack(spacing:6){
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("Search collections",text:$search).textFieldStyle(.plain)
                if !search.isEmpty{Button{search=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain).accessibilityLabel("Clear collection search")}
            }.padding(7).background(.quaternary,in:RoundedRectangle(cornerRadius:6))
            Picker("Experience",selection:$experience){
                Text("All experiences").tag(nil as WorkshopExperience?)
                ForEach(WorkshopExperience.allCases,id:\.self){group in Text(group.rawValue).tag(Optional(group))}
            }.labelsHidden().accessibilityLabel("Filter collections by experience")
            HStack{
                Text("Popular · past 7 days").font(.subheadline.weight(.medium))
                Spacer()
                if fetchingRanking{ProgressView().controlSize(.small).accessibilityLabel("Refreshing Steam ranking")}
                Button(action:refresh){Image(systemName:"arrow.clockwise")}.disabled(fetchingRanking).accessibilityLabel("Refresh popular collections")
            }.padding(.horizontal,4)
            if let suggestions{Text("Updated "+suggestions.fetched.formatted(date:.abbreviated,time:.shortened)+(rankingError != nil ? " · cached":"")).font(.caption).foregroundStyle(.secondary).padding(.horizontal,4)}
            if let rankingError{Label(rankingError,systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(.orange).lineLimit(2).padding(.horizontal,4)}
            List(selection:$selectedKey){
                ForEach(visibleGroups){group in
                    Section(group.title){
                        ForEach(group.rows){row in
                            HStack(spacing:8){
                                WorkshopArtwork(item:row.item,size:CGSize(width:44,height:44))
                                VStack(alignment:.leading,spacing:3){
                                    Text(row.title).font(.subheadline.weight(.medium)).lineLimit(2)
                                    Text(row.caption).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                                Spacer(minLength:2)
                                if let rank=row.rank{Text("#"+String(rank)).monospacedDigit().font(.caption).foregroundStyle(.secondary)}
                            }.padding(.vertical,3).tag(row.id)
                             .accessibilityElement(children:.combine)
                             .accessibilityLabel(row.title+(row.rank.map{", Steam rank "+String($0)} ?? "")+", "+row.caption)
                        }
                    }
                }
            }.listStyle(.sidebar).accessibilityLabel("Suggested Workshop collections")
             .overlay{if visibleGroups.isEmpty{ContentUnavailableView("No matching collections",systemImage:"magnifyingglass",description:Text("Change the search or experience filter."))}}
        }.padding(.trailing,8).frame(maxHeight:.infinity)
    }
    @ViewBuilder private var detail:some View {
        VStack(alignment:.leading,spacing:8){
            if let row=currentRow{
                if let collection=currentCollection,let inventory=m.inventory{
                    collectionDetail(collection,inventory:inventory,row:row)
                }else{
                    List{
                        collectionHeader(row.item,row:row)
                        if fetchingDetail{HStack{ProgressView().controlSize(.small);Text("Loading collection and installed-mod review…").foregroundStyle(.secondary)}}
                        else{Button("Review collection"){detailReload+=1}.buttonStyle(.borderedProminent)}
                        if let detailError{Label(detailError,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)}
                    }.listStyle(.inset)
                }
            }else{
                ContentUnavailableView("Choose a collection",systemImage:"square.stack.3d.up",description:Text("Select a recommendation, a popular collection or enter a Workshop URL.")).frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            if let detailError,currentRow==nil{Label(detailError,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)}
            Divider()
            HStack{
                Text("Separate local preset · no Steam subscriptions").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button("Import as new preset"){
                    if let collection=currentCollection{m.acceptWorkshopCollection(collection);imported()}
                }.buttonStyle(.borderedProminent).disabled(currentCollection==nil || m.inventory==nil || m.busy || fetchingDetail)
            }
        }.padding(.leading,8).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    private func collectionHeader(_ item:WorkshopItem,row:WorkshopCollectionRow)->some View {
        HStack(alignment:.top,spacing:12){
            WorkshopArtwork(item:item.previewURL == nil ? row.item:item,size:CGSize(width:116,height:92))
            VStack(alignment:.leading,spacing:5){
                Text(item.title).font(.title3.weight(.semibold)).fixedSize(horizontal:false,vertical:true)
                Text([item.experience?.rawValue,item.difficulty?.rawValue].compactMap{$0}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                Text(row.caption).font(.caption).foregroundStyle(.secondary)
                Link("Open in Steam Workshop",destination:item.url).font(.caption)
            }
            Spacer(minLength:0)
        }.padding(.vertical,6)
    }
    private func collectionDetail(_ collection:WorkshopCollection,inventory:ModInventory,row:WorkshopCollectionRow)->some View {
        let refs=collection.mods.map{workshopReference($0.id)}
        let resolved=inventory.resolveWorkshopReferences(refs)
        let current=Set((m.selectedMods?.ids ?? []).map(modKey))
        let missing=inventory.missing(resolved)
        let checks=inventory.checks(resolved)
        return List{
            collectionHeader(collection.item,row:row)
            if let description=collection.item.description,!description.isEmpty{
                Section("Creator description"){Text(description).font(.subheadline).textSelection(.enabled).lineLimit(10)}
            }
            Section("Review"){
                HStack{
                    VStack(alignment:.leading,spacing:3){
                        Text("\(collection.mods.count) items · \(missing.count) missing or ambiguous").font(.headline)
                        Text("Reviewed "+collection.fetched.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button{loaded.removeValue(forKey:collection.item.id);detailReload+=1}label:{Image(systemName:"arrow.clockwise")}.accessibilityLabel("Refresh collection review")
                }
                if collection.item.id=="2165341111"{
                    Text("Vanilla WOTC foundation. Use a separate preset for Long War.").font(.caption).foregroundStyle(.secondary)
                    Link("Author’s compatibility notes",destination:collection.item.url)
                }
                if collection.mods.contains(where:{$0.id=="2683996590"}){
                    Text("The official Long War of the Chosen author recommends starting one difficulty level lower if you are new to LWOTC.").font(.caption).foregroundStyle(.secondary)
                    Link("LWOTC guidance",destination:URL(string:"https://steamcommunity.com/workshop/filedetails/?id=2683996590")!)
                }
                if !checks.isEmpty{Text("\(checks.count) local advisory checks").font(.caption).foregroundStyle(.orange)}
            }
            Section("Workshop items · collection order"){
                ForEach(Array(collection.mods.enumerated()),id:\.element.id){index,item in
                    let id=inventory.resolvedWorkshopReference(workshopReference(item.id))
                    HStack(alignment:.top,spacing:10){
                        Text(String(index+1)).monospacedDigit().foregroundStyle(.secondary).frame(width:28,alignment:.trailing)
                        VStack(alignment:.leading,spacing:3){
                            Text(item.title).font(.subheadline).lineLimit(2)
                            if workshopReferenceID(id) != nil{Label("Missing or ambiguous",systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(.orange)}
                            else if current.contains(modKey(id)){Label("Already enabled",systemImage:"checkmark.circle").font(.caption).foregroundStyle(.secondary)}
                            else{Label("Installed, disabled",systemImage:"circle").font(.caption).foregroundStyle(.secondary)}
                        }
                        Spacer(minLength:2)
                        Link(destination:item.url){Image(systemName:"arrow.up.right.square")}.accessibilityLabel("Open "+item.title+" on Steam")
                    }.padding(.vertical,2)
                }
            }
            if !checks.isEmpty{
                Section("Local compatibility checks"){
                    ForEach(checks){issue in
                        VStack(alignment:.leading,spacing:3){
                            Text(issue.kind+": "+issue.owner).font(.subheadline.weight(.medium))
                            if !issue.related.isEmpty{Text(issue.related).font(.caption)}
                            Text(issue.message).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section{Text("Collection order is not a verified game load order. Missing items remain visible until you subscribe in Steam and refresh. Compatibility checks are advisory.").font(.caption).foregroundStyle(.secondary)}
        }.listStyle(.inset).accessibilityLabel("Collection review and ordered Workshop items")
    }
}
