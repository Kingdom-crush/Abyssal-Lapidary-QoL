-- LapidaryQoL for Abyssal Lapidary 1.0.6 / UE4SS 4.0.0
local slots = {}
local batch = true
local enabled = true
local function log(s) print("[LapidaryQoL] "..s.."\n") end
local function guard(fn)
    local ok,err=pcall(fn)
    if not ok then log("stopped: "..tostring(err)) end
end
local function later(ms,fn)
    ExecuteInGameThreadWithDelay(ms,function() if enabled then guard(fn) end end)
end
local function ok(o) return type(o)=="userdata" and o:IsValid() end
local function class(o) return o:GetClass():GetFName():ToString() end
local function id(o) return o:GetFName():ToString() end
local function context()
    local p=FindFirstOf("BP_GCMCPlayerController_C")
    if not ok(p) or not ok(p.Pawn) then return end
    local a=p.Pawn
    local kind=class(a)
    if kind~="BP_Workbench_C" and kind~="BP_OreStorage_C" then return end
    local gs=StaticFindObject("/Script/Engine.Default__GameplayStatics")
    if not ok(gs) or gs:IsGamePaused(p) then return end
    if kind=="BP_Workbench_C" then
        if a.bTutorialLock or a.ReceptionTableState or a.InDrag or not ok(a.ToolHandling)
            or not a.ToolHandling:IsStationActive() or not a:IsToolInputActive() then return end
        return p,a,"bench"
    end
    if a.StorageState~=0 or a.InDrag or a.InMovingCamera or a.bQuickDiscardMode or a.bOreInspectionActive
        or a.InManualIgnoreArrange or a.OreCraftBusy or not ok(a.SelectionOverlay) then return end
    return p,a,"store"
end
local dir=debug.getinfo(1,"S").source:match("^@(.+[\\/])")
local function readLanguage()
    local f=dir and io.open(dir.."../language.ini","r")
    if not f then return "auto" end
    local value=(f:read("*l") or ""):match("^%s*(%a+)%s*$")
    f:close()
    return (value=="zh" or value=="en") and value or "auto"
end
local language=readLanguage()
-- Follow the in-game language on each UI action unless the user chose a fixed language.
local function currentLanguage()
    local lib=StaticFindObject("/Script/Engine.Default__KismetInternationalizationLibrary")
    if not ok(lib) then return end
    local lang=lib:GetCurrentLanguage()
    if type(lang)~="string" then lang=lang:ToString() end
    if lang=="" then return end
    return lang:lower():sub(1,2)
end
local function ui(zh,en)
    if language~="auto" then return language=="zh" and zh or en end
    local success,lang=pcall(currentLanguage)
    if success and lang then return lang=="zh" and zh or en end
    return en
end
local function notice(p,s)
    log(s)
    if ok(p) then p:AddInform(FText(s),"LapidaryQoL",1,false,nil) end
end
local function ready(o)
    return ok(o) and class(o)=="BP_VoxelWorldCtl_C" and o.Calculating==false and o.WorldSeparating==false
        and o.StorageSeparationActive==false and ok(o["Output Data"])
end

-- A mineral is eligible only if a straight line from one of its cells
-- reaches the exterior along a grid axis without intersecting ANY other cell.
-- The six depth maps include known rock, unknown minerals and metal alike.
local function exposed(d)
    local groups=d.ContinuousMineralVoxelGroups
    if #groups==0 or #groups>4096 or d.TotalVoxelNum<1 or d.TotalVoxelNum>120000 then return nil end
    local expected=d.TotalVoxelNum
    if #d.VoxelPositionToContinuousMineralGroupId~=expected then return nil end
    local xy,xz,yz={},{},{}
    local count=0
    local function add(axis,a,b,depth,group,j)
        local row=axis[a]
        if not row then row={}; axis[a]=row end
        local v=row[b]
        if not v then row[b]={depth,group,j,depth,group,j}
        elseif depth<v[1] then v[1],v[2],v[3]=depth,group,j
        elseif depth>v[4] then v[4],v[5],v[6]=depth,group,j end
    end
    for i=1,#groups do
        local points=groups[i].VoxelPositions
        count=count+#points
        if #points==0 or count>expected then return nil end
        for j=1,#points do
            local v=points[j]
            local x,y,z=v.X,v.Y,v.Z
            add(xy,x,y,z,i,j)
            add(xz,x,z,y,i,j)
            add(yz,y,z,x,i,j)
        end
    end
    if count~=expected then return nil end
    local result={}
    for _,axis in ipairs({xy,xz,yz}) do
        for _,row in pairs(axis) do
            for _,v in pairs(row) do
                result[v[2]]=v[3];result[v[5]]=v[6]
            end
        end
    end
    return result
end
local function identify(o,lib)
    if not ready(o) then return 0 end
    local d=o["Output Data"]
    local groups=d.ContinuousMineralVoxelGroups
    if #groups==0 or #d.IdentifiedContinuousMineralGroupIds>=#groups then return 0 end
    local points=exposed(d)
    if not points then return 0 end
    local known={}
    for i=1,#d.IdentifiedContinuousMineralGroupIds do known[d.IdentifiedContinuousMineralGroupIds[i]]=true end
    local n=0
    for i=1,#groups do
        local g=groups[i]
        if points[i] and not known[g.GroupId] then
            local info=g.MineralIdentificationInfo
            if lib:MarkContinuousMineralGroupIdentified(d,g.VoxelPositions[points[i]],info) then
                o:UpdateMineralIdentification(info)
                n=n+1
            end
        end
    end
    return n
end
local function selection(a)
    local t,out={},{}
    if not ok(a.SelectionOverlay) or a.SelectionOverlay:IsSelectionGestureActive() then return out end
    if not a.SelectionOverlay:GetSelectionActionTargets(nil,t) then return out end
    for _,entry in ipairs(t) do
        local v=entry:get()
        if ok(v) and class(v)=="BP_VoxelWorldCtl_C" and v.InStorage and not v.bHidden then out[#out+1]=v end
    end
    return out
end
local function selectedTarget(list,m)
    for _,v in ipairs(list) do
        if v==m.TraceTarget or v==m.TraceVoxelWorldCtl then return id(v) end
    end
end
local function groupKey(list)
    local keys={}
    for _,v in ipairs(list) do keys[#keys+1]=id(v) end
    table.sort(keys)
    return table.concat(keys,";")
end
local session=0
local lastLens=nil
local function observe()
    if not batch then return end
    local p,a,k=context()
    if k~="store" or not ok(a.Monocle) then return end
    local list=selection(a)
    if #list<2 then lastLens=nil;return end
    if lastLens==id(a.SelectionOverlay) then
        lastLens=nil;session=session+1
        if a.Monocle.ShowingMonocle then a.Monocle:MonocleShow_Event() end
        return
    end
    lastLens=id(a.SelectionOverlay)
    session=session+1
    local token,key,start,previous,hits=session,groupKey(list),id(a),nil,0
    local function step(left)
        if token~=session then return end
        local pp,s,where=context()
        if where~="store" or id(s)~=start or not ok(s.Monocle) then return end
        local m=s.Monocle
        if not m.ShowingMonocle or not m.InOreStorage then lastLens=nil;return end
        local cur=selection(s)
        if groupKey(cur)~=key then return end
        local focus=selectedTarget(cur,m)
        hits=(focus and focus==previous) and hits+1 or 0
        previous=focus
        if hits>=3 then
            local lib=StaticFindObject("/Script/Voxel.Default__VoxelGCMC")
            if not ok(lib) then return end
            local changed,num=0,0
            for _,v in ipairs(cur) do
                local n=identify(v,lib)
                if n>0 then changed=changed+1;num=num+n end
            end
            notice(pp,ui("框选 %d 块，鉴定 %d 块，新增表面矿物 %d 处",
                "Selected %d | Identified %d | New deposits %d"):format(#cur,changed,num))
            return
        end
        if left>0 then later(110,function() step(left-1) end) end
    end
    if not a.Monocle.ShowingMonocle then a.Monocle:MonocleShow_Event() end
    later(160,function() step(140) end)
end

-- 1.0.6 uses GetWholeVoxelNum() <= 50 and the full material map.
-- Identification groups can lag behind separation. They are not the inventory.
-- DT_MineralMaterial, 1.0.6. This only fills the gap while identification
-- data is incomplete. It never overrides the game's material check.
local motherRock={
    [1]="SandStone",
    [2]="Shale",
    [3]="Marble",
    [4]="Basalt",
    [5]="Granite",
    [6]="Ripplite",
    [7]="Seastone",
    [8]="Coral",
    [9]="FrostRock",
    [10]="FirmIce",
    [11]="FleshRock",
    [34]="Obsidian",
    [39]="ManifoldResidue",
    [41]="Limestone",
    [60]="Quickstone",
    [105]="Quartzite",
    [106]="Gneiss",
    [107]="Peridotite",
    [108]="Corundumite",
    [109]="Serpentinite",
    [111]="Pallidbone",
    [112]="StarDross",
    [113]="Protoplasm",
    [114]="Blackstone",
    [115]="Azurebone",
    [117]="Moltstone",
    [118]="VasternityHide",
    [119]="Stonebloom",
    [120]="HardenedStonebloom",
    [121]="DenseStonebloom",
    [152]="ThawedSoil",
}
local function onlyMotherRock(d)
    local counts=d.Map_IndexToVoxelNum
    if not motherRock[d.Index_MaxVoxelNum] then return false end
    if #counts==1 then return true end
    -- Never infer the contents of a mixed piece from the largest component.
    -- If this loader can't enumerate the map, wait for identification data.
    local n,entries,valid=0,0,true
    local success=pcall(function()
        counts:ForEach(function(k,v)
            local index,amount=k:get(),v:get()
            if not motherRock[index] or amount<=0 then valid=false; return true end
            n=n+amount
            entries=entries+1
        end)
    end)
    return success and valid and entries==#counts and n==d.TotalVoxelNum
end

local function eligibleWaste(v)
    if not ready(v) or not v.InStorage or not ok(v.CurrentStorageMgr)
        or v.AsWorkbenchTarget then return nil,"placement pending" end
    if v.AsGood or not v.AchievementPlayerOwned or v.DestructionSealed then return nil,"ownership/seal" end
    local d=v["Output Data"]
    local total=d.TotalVoxelNum
    if total<1 or #d.Map_IndexToVoxelNum<1 then return nil,"empty material map" end
    if d.Index_MaxVoxelNum==58 then return nil,"HourBane" end
    if d.TotalAnomalyVariantVoxelNum~=0 then return nil,"anomaly" end
    if ok(v.DA_Item_Relic) or ok(v.RelicClass) or v.SpawnedRelic~=false or d.RelicSpawnNum~=0 then
        return nil,"relic data"
    end
    local groups=d.ContinuousMineralVoxelGroups
    local seen=0
    for i=1,#groups do
        local group=groups[i]
        local info=group.MineralIdentificationInfo
        if info.bAnomalyVariant~=false or info.MineralName:ToString()=="HourBane" then
            return nil,"special mineral"
        end
        seen=seen+#group.VoxelPositions
    end
    if seen~=total and not onlyMotherRock(d) then return nil,"groups pending" end
    local relic,blocked,attached={},{},{}
    v:HaveRelicActorContained(relic)
    v:IsForbiddenDiscardOrSellByOreAttachObject(blocked)
    v:HaveOreAttachObjectContained(attached)
    if relic.Have~=false or blocked.Forbid~=false or attached.Have~=false then return nil,"attached object" end
    return d
end

local function recycleStored(v)
    local d,why=eligibleWaste(v)
    if not d then return why end
    local total=d.TotalVoxelNum
    -- The native event first removes the item, then credits the original map.
    -- Do not call DiscardByPlayer or credit materials separately.
    local success,reason=pcall(function()
        if total>50 then d.TotalVoxelNum=50 end
        if d.TotalVoxelNum>50 then error("voxel limit unchanged") end
        v:RecycleStoredWasteAfterSeparation()
    end)
    if total>50 and ok(d) and d.TotalVoxelNum==50 then d.TotalVoxelNum=total end
    if not success then error(reason) end
    return "submitted"
end

local depositSerial=0
local function snapshot(o,w)
    depositSerial=depositSerial+1
    local job={serial=depositSerial,source=id(o),bench=id(w),storage=id(w.OreStorage),
        existing={},kind=ok(o.PDA_Ore) and id(o.PDA_Ore),total=o["Output Data"].TotalVoxelNum,
        handled={},stable={},children={},accounted=0}
    for _,v in ipairs(FindAllOf("BP_VoxelWorldCtl_C") or {}) do
        if ok(v) then job.existing[id(v)]=true end
    end
    return job
end

local function checkResult(submitted)
    local remaining={}
    for _,v in ipairs(FindAllOf("BP_VoxelWorldCtl_C") or {}) do
        if ok(v) and submitted[id(v)] and v.InStorage and ok(v.CurrentStorageMgr) then
            remaining[id(v)]=true
        end
    end
    for key,desc in pairs(submitted) do
        log((remaining[key] and "still stored " or "left storage ")..desc)
    end
end

local function finish(job,tries)
    if job.serial~=depositSerial then return end
    local function retry(why)
        if tries>0 then later(180,function() finish(job,tries-1) end)
        else log("deposit end "..job.source.." "..why) end
    end
    -- UI focus can move to storage or another ore before separation completes.
    -- Resolve actors afresh, and never keep UE object handles across timers.
    local p=FindFirstOf("BP_GCMCPlayerController_C")
    if not ok(p) or not ok(p.Pawn) then return retry("no player") end
    local a=p.Pawn
    if class(a)=="BP_OreStorage_C" then
        if id(a)~=job.storage then return end
        if a.StorageState~=0 or a.InDrag or a.bQuickDiscardMode or a.bOreInspectionActive or a.OreCraftBusy
            or not ok(a.SelectionOverlay) or a.SelectionOverlay:IsSelectionGestureActive()
            or #selection(a)>0 then return retry("storage busy") end
    elseif class(a)=="BP_Workbench_C" then
        if id(a)~=job.bench or not ok(a.OreStorage) or id(a.OreStorage)~=job.storage then return end
    else return retry("away") end
    local gs=StaticFindObject("/Script/Engine.Default__GameplayStatics")
    if not ok(gs) or gs:IsGamePaused(p) then return retry("paused") end
    local pieces,amount={},0
    local waiting=false
    local all=FindAllOf("BP_VoxelWorldCtl_C") or {}
    for _,v in ipairs(all) do
        if ok(v) and id(v)==job.source then
            local children=v.WorldCtls_Separating
            if children and (v.WorldSeparating or v.StorageSeparationActive) then
                for i=1,#children do
                    local child=children[i]
                    if ok(child) and not job.existing[id(child)] then job.children[id(child)]=true end
                end
            end
            break
        end
    end
    for _,v in ipairs(all) do
        if ok(v) then
            local key=id(v)
            local mine=key==job.source or (not job.existing[key] and (job.children[key]
                or (job.kind and v.AchievementPlayerSeparated and ok(v.PDA_Ore) and id(v.PDA_Ore)==job.kind)))
            if mine and not job.handled[key] then
                if not ready(v) or not v.InStorage or not ok(v.CurrentStorageMgr) or v.AsWorkbenchTarget then
                    waiting=true
                    job.stable[key]=nil
                else
                    local d=v["Output Data"]
                    local n=d.TotalVoxelNum
                    local sig=tostring(n).."/"..tostring(d.Index_MaxVoxelNum).."/"..tostring(#d.Map_IndexToVoxelNum)
                    amount=amount+n
                    if job.stable[key]==sig then pieces[key]=v else waiting=true end
                    job.stable[key]=sig
                end
            end
        end
    end
    local found=amount+job.accounted
    if found==0 then return retry("no stored pieces") end
    if found>job.total then return retry("ambiguous return") end
    -- Some fragments are already removed by the game. Don't require equality.
    if (waiting or found<job.total) and tries>18 then return retry("settling") end
    local submitted={}
    local pending=waiting or (found<job.total and tries>12)
    for key,v in pairs(pieces) do
        if ok(v) and not job.handled[key] then
            guard(function()
                local d=v["Output Data"]
                local n=d.TotalVoxelNum
                local desc=key.." index="..d.Index_MaxVoxelNum.." "..(motherRock[d.Index_MaxVoxelNum] or "other")
                    .." voxels="..n.." materials="..#d.Map_IndexToVoxelNum.." groups="..#d.ContinuousMineralVoxelGroups
                job.handled[key]=true -- never repeat a partially executed event
                local result=recycleStored(v)
                if result=="submitted" then
                    submitted[key]=desc
                elseif tries>0 and (result=="placement pending" or result=="groups pending"
                    or result=="empty material map" or result=="ownership/seal") then
                    pending=true
                    job.handled[key]=nil
                    return
                else log("kept "..desc.." reason="..result) end
                job.accounted=job.accounted+n
            end)
        end
    end
    if next(submitted) then later(550,function() checkResult(submitted) end) end
    if pending then retry("unsettled or protected") end
end

local cooling=false
local function quick()
    if cooling then return false end
    local p,a,k=context()
    if not p then return false end
    local c,o,b
    if a.Leaving or a.bTraceRestricted then return false end
    if k=="store" then
        if a.InShiftQuick or a.SelectionOverlay:IsSelectionGestureActive() or #selection(a)>1 then return false end
        c=a["WBP Storage Click Ore"]
        o=a.VoxelWorldCtlCLicked
        if not ready(o) or not o.InStorage then return false end
        if ok(c) then b=c.Button_StartProcess end
    else
        if a.ToolHandling:IsHoldingTool() or a.ToolHandling:IsRotatingTarget() then return false end
        c=a.ToolHandling.OreInfoCard
        o=a.CurrentVoxelWorldCtl
        if not ready(o) or o.InStorage then return false end
        if ok(c) then b=c.Button_PlaceInStorage end
    end
    if not ok(c) or not c:IsInViewport() or not c:IsVisible() or c.InDestroy or not c.EnabledInteraction
        or c["Voxel World Ctl"]~=o or not ok(b) or b:GetVisibility()~=0 or not b:GetIsEnabled() then return false end
    cooling=true
    later(950,function() cooling=false end)
    if k=="store" then
        log("process "..id(o))
        c:BndEvt__WBP_StorageClickOre_Button_StartProcess_K2Node_ComponentBoundEvent_1_Click__DelegateSignature()
    else
        log("deposit "..id(o))
        local job=ok(a.OreStorage) and snapshot(o,a)
        c:BndEvt__WBP_InfoClickOre_Button_PlaceInStorage_K2Node_ComponentBoundEvent_3_Click__DelegateSignature()
        if job then later(150,function() finish(job,21) end) end
    end
    return true
end

-- Store only tool class names. Never execute the contents of the settings file.
local settings=dir and (dir.."../bindings.ini")
local function readKeys(path)
    local f=io.open(path,"r")
    if not f then return nil end
    local keys={}
    for line in f:lines() do
        local digit,code=line:match("^(%d)=(BP_Tool_[%w_]+_C)%s*$")
        if digit then keys[digit=="0" and 10 or tonumber(digit)]=code end
    end
    f:close()
    return keys
end
if settings then slots=readKeys(settings) or readKeys(settings..".bak") or {} end
local function saveKeys()
    if not settings then return false end
    local rows={}
    for i=1,10 do
        if slots[i] then
            if not slots[i]:match("^BP_Tool_[%w_]+_C$") then return false end
            rows[#rows+1]=("%d=%s\n"):format(i%10,slots[i])
        end
    end
    local tmp,bak=settings..".tmp",settings..".bak"
    local f=io.open(tmp,"w")
    if not f then return false end
    local written=f:write(table.concat(rows))
    if not f:close() or not written then os.remove(tmp); return false end
    local previous=io.open(settings,"r")
    if previous then
        previous:close()
        os.remove(bak)
        if not os.rename(settings,bak) then os.remove(tmp);return false end
    end
    if os.rename(tmp,settings) then return true end
    if previous then os.rename(bak,settings) end
    os.remove(tmp)
    return false
end

-- Use game data for the localized label and texture; ignore unused and test assets.
local function catalogue()
    local tools={}
    for _,d in ipairs(FindAllOf("BPPDA_Item_Tool_C") or {}) do
        if ok(d) and ok(d.ActorClass) and not id(d):find("Developer") and not id(d):match("^OB_") then
            tools[id(d.ActorClass)]=d
        end
    end
    return tools
end
-- Short labels for the hotbar when the mod language differs from the game's.
local toolNames={
    Chisel={"凿子","Chisel"},Chisel_CurvedChisel={"弯凿","Gouge"},
    Chisel_PointedChisel={"尖凿","Point chisel"},Chisel_Precision={"精密小凿","Fine chisel"},
    Chisel_Shovel={"铲子","Shovel"},Chisel_Hammer={"锤子","Hammer"},
    Chisel_HandDrill={"手钻","Hand drill"},Chisel_BevelKnife={"斜刃刀","Bevel knife"},
    Chisel_NoduleDetectHammer={"探测锤","Probe hammer"},Plier={"钳子","Pliers"},
    Whetstone={"磨刀石","Whetstone"},Blowtorch={"燃料喷枪","Blowtorch"},
    MagnifyingGlass={"放大镜","Magnifier"},Camera={"相机","Camera"},
    CopingSaw={"线锯","Coping saw"},CopingSaw_Separation={"分离锯","Parting saw"},
    DebrisCleaner_Brush={"刷子","Brush"},DebrisCleaner={"清理器","Cleaner"},
    DebrisRecycler={"碎屑回收器","Recycler"},Sprayer={"喷雾器","Sprayer"},
    DesktopVacuum={"桌面吸尘器","Vacuum"},Sandpaper={"砂纸","Sandpaper"},
    ProbeInspector={"探针","Probe"},RepairGreaseInjector={"修复注射器","Repair tool"},
    ActivationDetector={"激活探测器","Detector"},PurificationStake={"净化桩","Purifier"},
    Compass={"指南针","Compass"},RuneKnife={"符文刀","Rune knife"},
    InjectorBase={"注射器","Injector"},CorruptionInjector={"腐化注射器","Injector"},
    CorruptionDetector={"腐化探测器","Detector"},MiniTorch={"小型喷枪","Mini torch"},
    Dynamite={"炸药","Dynamite"},Dynamite_Blue={"蓝色炸药","Blue charge"},
    Dynamite_Purify={"净化炸药","Purifier"}
}
local function label(d,key)
    local name=key:gsub("^BP_Tool_",""):gsub("_C$",""):gsub("_S$","")
    local pair=toolNames[name]
    local success,lang=pcall(currentLanguage)
    local target=language=="auto" and (success and lang=="zh" and "zh" or "en") or language
    if ok(d) and (not pair or (success and lang==target)) then
        local n=d.Name:ToString()
        if #n>0 then return n end
    end
    if pair then return pair[target=="zh" and 1 or 2] end
    return (name:gsub("_"," "))
end
local function rgba(r,g,b,a) return {R=r,G=g,B=b,A=a or 1} end
local gold=rgba(.96,.67,.29)
local cream=rgba(1,.89,.69)
local activeBar
local hudNumber=0
local reveal=0
local function removeBar()
    reveal=0
    hudNumber=hudNumber+1
    if ok(activeBar) then activeBar:RemoveFromParent() end
    activeBar=nil
end
-- Keep the existing reveal progress across quick tool changes. Every new
-- display invalidates callbacks from the preceding panel, including its exit.
local function moveBar(panel,anchor,t)
    reveal=t
    anchor:SetPosition({X=0,Y=-110+158*t})
    panel:SetRenderOpacity(t)
end
local function animate(panel,anchor,from)
    local serial=hudNumber
    local function frame(ms,t)
        ExecuteInGameThreadWithDelay(ms,function()
            if serial~=hudNumber then return end
            guard(function()
                if ok(panel) and ok(anchor) then moveBar(panel,anchor,t) end
            end)
        end)
    end
    ExecuteInGameThreadWithDelay(1900,function()
        if serial==hudNumber then guard(removeBar) end
    end)
    if from<1 then
        for j=1,12 do frame(15*j,1-(1-from)*(1-j/12)^3) end
    end
    for j=1,14 do frame(1675+j*15,1-(j/14)^2) end
    moveBar(panel,anchor,from)
end
local function showBar(w,active,tools)
    local from=ok(activeBar) and reveal or 0
    removeBar()
    local host=FindFirstOf("WBP_BuildStamp_C")
    if not ok(host) or not host:IsInViewport() or not host:IsVisible() then host=w.WBP_Workbench end
    if not ok(host) or not ok(host.WidgetTree) then return end
    local tree=host.WidgetTree
    local root=tree.RootWidget
    if not ok(root) or class(root)~="CanvasPanel" then return end
    local function make(kind)
        local c=StaticFindObject("/Script/UMG."..kind)
        if not ok(c) then error(kind) end
        local v=StaticConstructObject(c,tree)
        if not ok(v) then error("create "..kind) end
        v:SetVisibility(3)
        return v
    end
    local panel=make("CanvasPanel")
    local function place(v,x,y,width,height)
        local s=panel:AddChildToCanvas(v)
        s:SetPosition({X=x,Y=y});s:SetSize({X=width,Y=height})
    end
    local function box(x,y,sx,sy,color)
        local b=make("Border")
        b:SetBrushColor(color)
        place(b,x,y,sx,sy)
    end
    local function text(str,x,y,width,size,color)
        local t=make("TextBlock")
        t.Font.Size=size
        t:SetText(FText(str))
        t:SetJustification(1)
        t:SetColorAndOpacity({SpecifiedColor=color,ColorUseRule=0})
        place(t,x,y,width,size*2+6)
    end
    local pitch=80
    local width=pitch*11+16
    box(0,0,width,102,rgba(.009,.005,.004,.91))
    box(0,0,width,1,rgba(.55,.32,.16,.95))
    box(0,101,width,1,rgba(.55,.32,.16,.95))
    for i=0,10 do
        local x=10+i*pitch
        local on=i==active
        local code=slots[i]
        local d=tools[code]
        local line=on and gold or rgba(.25,.16,.09)
        box(x,9,76,84,line)
        box(x+1,10,74,82,on and rgba(.20,.092,.025) or rgba(.033,.021,.017))
        local icon
        if i==0 then
            icon=StaticFindObject("/Game/AGCMC/UIMisc/Texture/T_Icon_Hand.T_Icon_Hand")
        elseif ok(d) then icon=d.Icon end
        if ok(icon) and class(icon)=="Texture2D" then
            local image=make("Image")
            image:SetBrushFromTexture(icon,false)
            place(image,x+15,14,48,48)
        elseif i==0 then
            -- An open palm when the hand texture isn't resident in this scene.
            local c=on and gold or cream
            box(x+26,38,27,16,c);box(x+30,54,19,5,c)
            for j,top in ipairs({24,19,22,28}) do box(x+19+j*7,top,6,39-top,c) end
            box(x+19,32,6,12,c);box(x+22,41,5,7,c)
        end
        if i==0 or code then
            local title=i==0 and ui("空手","Empty hands") or label(d,code)
            local budget=title:find("[^%z\1-\127]") and 54 or 99
            local size=math.min(12,math.max(6,math.floor(budget/(utf8.len(title) or 5))))
            text(title,x+1,65,74,size,cream)
        else
            box(x+31,51,14,1,rgba(.34,.22,.14))
        end
        box(x,9,20,21,on and gold or rgba(.13,.08,.045))
        text(i==0 and '~' or tostring(i%10),x,9,20,12,on and rgba(.025,.008,.002) or cream)
    end
    local anchor=root:AddChildToCanvas(panel)
    activeBar=panel
    anchor:SetAnchors({Minimum={X=.5,Y=0},Maximum={X=.5,Y=0}})
    anchor:SetAlignment({X=.5,Y=0})
    anchor:SetSize({X=width,Y=102});anchor:SetZOrder(90)
    animate(panel,anchor,from)
end

local function eligible(t,w)
    return ok(t) and not t.bHidden and not t.IsPhantom and t.CanBeMoveByWorkbench and t.BPWorkbench==w
end
-- Workbench.GetClosestPositionOnToolPlane projects onto the horizontal tool
-- surface. GetToolRestTransform applies the inverse PlacePivot afterwards.
-- Keep only the pickup footprint, never the height of a moving tool.
local rest,manual
local function toolSurface(w)
    local plane=w.ToolPlacePlane
    if not ok(plane) then return end
    return plane:K2_GetActorLocation().Z
end
local function footprint(w,t,surface)
    if not ok(t.PlacePivot) then return end
    local pos=t.PlacePivot:K2_GetComponentLocation()
    if not (math.abs(pos.X)<1e8 and math.abs(pos.Y)<1e8) then return end
    -- A tool taken out of the toolbox can start off the table.
    if surface and not (math.abs(pos.Z-surface)<=3) then return end
    return {tool=t:GetAddress(),bench=w:GetAddress(),x=pos.X,y=pos.Y}
end
local function matches(point,w,t)
    return point and point.tool==t:GetAddress() and point.bench==w:GetAddress()
end
-- Capture the mouse pickup before the game moves the tool into the hand.
-- A failed pickup must not overwrite the current tool's return position.
local function rememberHeld(w,held)
    if ok(held) and matches(manual,w,held) then rest,manual=manual,nil end
end
guard(function()
    RegisterHook("/Script/GCMC.ToolHandlingComponent:RequestPickUp",function(ctx,target)
        if not enabled then return end
        guard(function()
            local h,t=ctx:get(),target:get()
            if not ok(h) or not ok(t) or t==h.HeldTool or not class(t):match("^BP_Tool_") then return end
            local w=t.BPWorkbench
            if not ok(w) or w.ToolHandling~=h or w.ReceptionTableState or not h:IsStationActive() then return end
            rememberHeld(w,h.HeldTool)
            manual=nil
            if not ok(h.HeldTool) then rest=nil end
            local z=toolSurface(w)
            if z and eligible(t,w) and not h:IsToolSettling(t) then manual=footprint(w,t,z) end
        end)
    end)
    log("pickup tracking registered")
end)
local function returnPoint(w,held,z)
    rememberHeld(w,held)
    if matches(rest,w,held) then
        return {X=rest.x,Y=rest.y,Z=z}
    end
end
local function placeByHand(p)
    notice(p,ui("请先用鼠标把工具放到桌面空位","Place the tool on a clear spot by hand first."))
end
-- Slot 0 denotes empty hands; the physical number 0 uses slot 10.
local function emptyHand(p,w,h,held)
    if not ok(held) then return not h:IsHoldingTool() end
    if not h:IsHoldingTool() or h:IsToolSettling(held) then return false end
    local z=toolSurface(w)
    if not z then return false end
    local dest=returnPoint(w,held,z)
    if not dest then placeByHand(p);return nil end
    if not h:RequestRelease(1,dest) then return false end
    rest,manual=nil,nil
    log("empty hands")
    return true
end
local function tool(i,bind)
    local p,w,k=context()
    if k~="bench" or w.bToolUIHovered or w.Leaving or w.bTraceRestricted or ok(w.ActiveHouseUpgradeWidget) then return end
    local h=w.ToolHandling
    local held=h.HeldTool
    if h:IsRotatingTarget() or h:IsUseBlocked() or (h:GetState()~=1 and h:GetState()~=3) then return end
    if ok(held)~=h:IsHoldingTool() or (ok(held) and h:IsToolSettling(held)) then return end
    local items=catalogue()
    if bind then
        if not eligible(held,w) then notice(p,ui("请先拿起要绑定的工具","Pick up a tool before binding it."));return end
        slots[i]=class(held)
        local saved=saveKeys()
        guard(function() showBar(w,i,items) end)
        local msg=ui("已将 %s 绑定至快捷键 %d","Bound %s to key %d"):format(label(items[slots[i]],slots[i]),i%10)
        notice(p,saved and msg or (msg..ui("（写入失败，仅本次有效）"," (Couldn't save. Active for this session only.)")))
        return
    end
    if i==0 or (ok(held) and class(held)==slots[i]) then
        local released=emptyHand(p,w,h,held)
        if released then
            guard(function() showBar(w,0,items) end)
        elseif released==false then
            notice(p,ui("暂时无法放下工具，请稍后再试","Can't put the tool down yet. Try again shortly."))
        end
        return
    end
    guard(function() showBar(w,i,items) end)
    if not slots[i] then return end
    local z=toolSurface(w)
    if not z then notice(p,ui("暂时无法定位工具放置面，请稍后再试","Can't find the work surface. Try again shortly."));return end
    local back=ok(held) and returnPoint(w,held,z)
    if ok(held) and not back then placeByHand(p);return end
    for _,t in ipairs(FindAllOf("BP_Tool_C") or {}) do
        if eligible(t,w) and class(t)==slots[i] and not h:IsToolSettling(t) then
            local saved=footprint(w,t)
            if not saved then notice(p,ui("暂时无法定位工具，请稍后再试","Can't locate the tool. Try again shortly."));return end
            h:CloseOreInfoCard()
            if h:RequestPickUp(t,back or {X=saved.x,Y=saved.y,Z=z}) then
                rest,manual=saved,nil
                log("slot "..i.." -> "..slots[i])
            end
            return
        end
    end
    notice(p,ui("%d 键对应的工具未摆在加工台上","The tool bound to key %d isn't on the workbench."):format(i%10))
end

-- Pick up an unreachable unbound tool without swapping or moving any others.
-- Start nearest the old fallback point, then cycle after each manual drop.
local recovered={}
local function recover()
    local p,w,k=context()
    if k~="bench" or w.bToolUIHovered or w.Leaving or w.bTraceRestricted or ok(w.ActiveHouseUpgradeWidget) then return end
    local h=w.ToolHandling
    if h:IsHoldingTool() or ok(h.HeldTool) then placeByHand(p);return end
    if h:GetState()~=1 or h:IsUseBlocked() or h:IsRotatingTarget() then return end
    local z=toolSurface(w)
    if not z then return end
    local bound,list={},{}
    for _,code in pairs(slots) do bound[code]=true end
    local point=w.TargetPoint_LeavePlaceTool
    local edge=ok(point) and point:K2_GetComponentLocation()
    for _,t in ipairs(FindAllOf("BP_Tool_C") or {}) do
        if eligible(t,w) and not bound[class(t)] and not h:IsToolSettling(t) then
            local pos=footprint(w,t)
            if pos then
                local dist=edge and ((pos.x-edge.X)^2+(pos.y-edge.Y)^2) or 0
                list[#list+1]={actor=t,pos=pos,dist=dist}
            end
        end
    end
    table.sort(list,function(a,b)
        if a.dist==b.dist then return a.pos.tool<b.pos.tool end
        return a.dist<b.dist
    end)
    local nextTool
    for _,entry in ipairs(list) do
        if not recovered[entry.pos.tool] then nextTool=entry;break end
    end
    if not nextTool then recovered={};nextTool=list[1] end
    if not nextTool then
        notice(p,ui("桌上没有可找回的未绑定工具","No unbound tools available on the workbench."))
        return
    end
    h:CloseOreInfoCard()
    local pos=nextTool.pos
    recovered[pos.tool]=true
    if h:RequestPickUp(nextTool.actor,{X=pos.x,Y=pos.y,Z=z}) then
        rest,manual=nil,nil
        placeByHand(p)
    else
        notice(p,ui("未能拿起工具，再按 Ctrl+F7 尝试下一个","Pickup failed. Press Ctrl+F7 to try the next tool."))
    end
end

local counter=0
local function request()
    local p,a,k=context()
    if not p or cooling then return end
    counter=counter+1
    local seq,where=counter,id(a)
    local function check(n)
        if seq~=counter or cooling then return end
        local player,station,mode=context()
        if not player or mode~=k or id(station)~=where then return end
        if quick() or n<=0 then return end
        later(45,function() check(n-1) end)
    end
    later(50,function() check(10) end)
end


local function onKey(key,mods,fn)
    local callback=function()
        ExecuteInGameThread(function() if enabled then guard(fn) end end)
    end
    if mods then RegisterKeyBind(key,mods,callback) else RegisterKeyBind(key,callback) end
end
for i=1,10 do
    onKey(48+(i%10),nil,function() tool(i,false) end)
    onKey(48+(i%10),{ModifierKey.CONTROL},function() tool(i,true) end)
end
onKey(0xC0,nil,function() tool(0,false) end) -- VK_OEM_3 (backtick, left of 1)
onKey(Key.LEFT_MOUSE_BUTTON,{ModifierKey.ALT},request)
onKey(Key.F8,nil,request)
onKey(Key.F7,{ModifierKey.CONTROL},recover)
onKey(Key.F,nil,function() later(115,observe) end)
RegisterKeyBind(Key.F9,function()
    ExecuteInGameThread(function()
        guard(function()
            enabled=not enabled
            lastLens=nil; session=session+1; counter=counter+1; cooling=false; depositSerial=depositSerial+1
            if not enabled then rest,manual,recovered=nil,nil,{}; removeBar() end
            local p=FindFirstOf("BP_GCMCPlayerController_C")
            notice(p,enabled and ui("快捷助手已启用","Lapidary QoL enabled") or ui("快捷助手已暂停","Lapidary QoL paused"))
        end)
    end)
end)
log("v1.0.5 ready: language="..language.." OEM_3 / Alt+LMB / F8 / F / 1-0 / Ctrl+number / Ctrl+F7 / F9")
