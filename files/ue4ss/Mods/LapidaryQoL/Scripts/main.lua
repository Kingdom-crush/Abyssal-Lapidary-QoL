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
            notice(pp,("框选 %d 块，鉴定 %d 块，新增表面矿物 %d 处"):format(#cur,changed,num))
            return
        end
        if left>0 then later(110,function() step(left-1) end) end
    end
    if not a.Monocle.ShowingMonocle then a.Monocle:MonocleShow_Event() end
    later(160,function() step(140) end)
end

-- 1.0.6 checks TotalVoxelNum <= 50 in RecycleStoredWasteAfterSeparation.
-- The engine checks the original material map and credits each full map entry.
-- Only extend the post-separation event for a single Alt/F8 deposit.
local function recycleLarge(v)
    if not ready(v) or not v.InStorage or not ok(v.CurrentStorageMgr)
        or v.AsWorkbenchTarget or v.AsGood or not v.AchievementPlayerOwned
        or v.DestructionSealed or ok(v.DA_Item_Relic) or ok(v.RelicClass)
        or v.SpawnedRelic~=false then return end
    local d=v["Output Data"]
    local total=d.TotalVoxelNum
    if total<=50 or d.RelicSpawnNum~=0 or d.TotalAnomalyVariantVoxelNum~=0
        or #d.Map_IndexToVoxelNum<1 or #d.ContinuousMineralVoxelGroups==0 then return end
    local seen=0
    for i=1,#d.ContinuousMineralVoxelGroups do
        local group=d.ContinuousMineralVoxelGroups[i]
        local info=group.MineralIdentificationInfo
        if info.bAnomalyVariant~=false or info.MineralName:ToString()=="HourBane" then return end
        seen=seen+#group.VoxelPositions
    end
    if seen~=total then return end
    local relic,blocked={},{}
    v:HaveRelicActorContained(relic)
    v:IsForbiddenDiscardOrSellByOreAttachObject(blocked)
    if relic.Have~=false or blocked.Forbid~=false then return end

    -- No timers or yields inside this scope. Restore even on a rejected call.
    -- The original event handles attachments, protection, removal and rewards.
    local key=id(v)
    local success,reason=pcall(function()
        d.TotalVoxelNum=50
        if d.TotalVoxelNum==50 then v:RecycleStoredWasteAfterSeparation() end
    end)
    if ok(d) and d.TotalVoxelNum==50 then d.TotalVoxelNum=total end
    if not success then error(reason) end
    log("native recycle check "..key.." voxels="..total)
end

local depositSerial=0
local function snapshot(o,w)
    depositSerial=depositSerial+1
    local job={serial=depositSerial,source=id(o),bench=id(w),storage=id(w.OreStorage),
        existing={},kind=ok(o.PDA_Ore) and id(o.PDA_Ore),total=o["Output Data"].TotalVoxelNum}
    for _,v in ipairs(FindAllOf("BP_VoxelWorldCtl_C") or {}) do
        if ok(v) then job.existing[id(v)]=true end
    end
    return job
end
local function finish(job,tries)
    if job.serial~=depositSerial or job.done then return end
    local function retry()
        if tries>0 then later(220,function() finish(job,tries-1) end) end
    end
    local _,w,k=context()
    if not k then return retry() end
    if k=="store" then
        if w.SelectionOverlay:IsSelectionGestureActive() or #selection(w)>0 then return end
        w=w.Workbench
    end
    if not ok(w) or id(w)~=job.bench or not ok(w.OreStorage) or id(w.OreStorage)~=job.storage then return end
    if ok(w.CurrentVoxelWorldCtl) then
        if id(w.CurrentVoxelWorldCtl)==job.source then retry() end
        return
    end
    local pieces,amount={},0
    for _,v in ipairs(FindAllOf("BP_VoxelWorldCtl_C") or {}) do
        if ok(v) and (id(v)==job.source or
            (job.kind and not job.existing[id(v)] and v.AchievementPlayerSeparated
                and ok(v.PDA_Ore) and id(v.PDA_Ore)==job.kind)) then
            if not ready(v) then return retry() end
            if v.InStorage and ok(v.CurrentStorageMgr) then
                amount=amount+v["Output Data"].TotalVoxelNum
                pieces[#pieces+1]=v
            end
        end
    end
    if amount==0 then return retry() end
    if amount>job.total then log("Ambiguous deposit, skipping");return end
    -- Small pieces may already have been reclaimed by vanilla.
    if amount<job.total and tries>5 then return retry() end
    job.done=true
    for _,v in ipairs(pieces) do
        guard(function() recycleLarge(v) end)
    end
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
        if job then later(480,function() finish(job,7) end) end
    end
    return true
end

-- Store only tool class names. Never execute the contents of the settings file.
local dir=debug.getinfo(1,"S").source:match("^@(.+[\\/])")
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
local function label(d,key)
    if ok(d) then
        local n=d.Name:ToString()
        if #n>0 then return n end
    end
    return (key:gsub("^BP_Tool_",""):gsub("_C$",""):gsub("_"," "))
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
    anchor:SetPosition({X=0,Y=110-158*t})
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
            local title=i==0 and "空手" or label(d,code)
            local size=math.min(12,math.max(7,math.floor(54/(utf8.len(title) or 5))))
            text(title,x+1,65,74,size,cream)
        else
            box(x+31,51,14,1,rgba(.34,.22,.14))
        end
        box(x,9,20,21,on and gold or rgba(.13,.08,.045))
        text(i==0 and '·' or tostring(i%10),x,i==0 and 4 or 9,20,i==0 and 18 or 12,on and rgba(.025,.008,.002) or cream)
    end
    local anchor=root:AddChildToCanvas(panel)
    activeBar=panel
    anchor:SetAnchors({Minimum={X=.5,Y=1},Maximum={X=.5,Y=1}})
    anchor:SetAlignment({X=.5,Y=1})
    anchor:SetSize({X=width,Y=102});anchor:SetZOrder(90)
    animate(panel,anchor,from)
end

local function eligible(t,w)
    return ok(t) and not t.bHidden and t.CanBeMoveByWorkbench and t.BPWorkbench==w
end
local rest={}
-- Slot 0 denotes empty hands; the physical number 0 uses slot 10.
local function emptyHand(w,h,held)
    if not ok(held) then return not h:IsHoldingTool() end
    if not h:IsHoldingTool() or h:IsToolSettling(held) then return false end
    local dest=rest[id(held)]
    if not dest then
        -- Mouse pickup: use the station's own tool drop point.
        local point=w.TargetPoint_LeavePlaceTool
        if not ok(point) then point=h:GetLeavePoint() end
        if not ok(point) then return false end
        local pos=point:K2_GetComponentLocation()
        dest={X=pos.X,Y=pos.Y,Z=pos.Z}
    end
    if not h:RequestRelease(1,dest) then return false end
    rest={}
    log("empty hands")
    return true
end
local function tool(i,bind)
    local p,w,k=context()
    if k~="bench" or w.bToolUIHovered or w.Leaving or w.bTraceRestricted or ok(w.ActiveHouseUpgradeWidget) then return end
    local h=w.ToolHandling
    local held=h.HeldTool
    if h:IsRotatingTarget() or h:IsUseBlocked() or (h:GetState()~=1 and h:GetState()~=3) then return end
    local items=catalogue()
    if bind then
        if not eligible(held,w) then notice(p,"请先拿起要绑定的工具");return end
        slots[i]=class(held)
        local saved=saveKeys()
        guard(function() showBar(w,i,items) end)
        local msg=("已将 %s 绑定至快捷键 %d"):format(label(items[slots[i]],slots[i]),i%10)
        notice(p,saved and msg or (msg.."（写入失败，仅本次有效）"))
        return
    end
    if i==0 or (ok(held) and class(held)==slots[i]) then
        if emptyHand(w,h,held) then
            guard(function() showBar(w,0,items) end)
        else
            notice(p,"暂时无法放下工具，请稍后再试")
        end
        return
    end
    guard(function() showBar(w,i,items) end)
    if not slots[i] then return end
    local back=ok(held) and rest[id(held)]
    for _,t in ipairs(FindAllOf("BP_Tool_C") or {}) do
        if eligible(t,w) and class(t)==slots[i] and not h:IsToolSettling(t) then
            h:CloseOreInfoCard()
            local pos=t:K2_GetActorLocation()
            local saved={X=pos.X,Y=pos.Y,Z=pos.Z}
            if h:RequestPickUp(t,back or saved) then
                rest={[id(t)]=saved}
                log("slot "..i.." -> "..slots[i])
            end
            return
        end
    end
    notice(p,("%d 键对应的工具未摆在加工台上"):format(i%10))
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
onKey(0xC0,nil,function() tool(0,false) end) -- VK_OEM_3 (· / backtick, left of 1)
onKey(Key.LEFT_MOUSE_BUTTON,{ModifierKey.ALT},request)
onKey(Key.F8,nil,request)
onKey(Key.F,nil,function() later(115,observe) end)
RegisterKeyBind(Key.F9,function()
    ExecuteInGameThread(function()
        guard(function()
            enabled=not enabled
            lastLens=nil; session=session+1; counter=counter+1; cooling=false; depositSerial=depositSerial+1
            if not enabled then removeBar() end
            local p=FindFirstOf("BP_GCMCPlayerController_C")
            notice(p,enabled and "快捷助手已启用" or "快捷助手已暂停")
        end)
    end)
end)
log("v1 ready: OEM_3 / Alt+LMB / F8 / F / 1-0 / Ctrl+number / F9")
