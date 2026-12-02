-- ╔══════════════════════════════════════════════════════╗
-- ║         VANTA SUITE — The Rake Remastered            ║
-- ║  Stick · UV · Tracker · ESP · Supply · Auto Scrap    ║
-- ╚══════════════════════════════════════════════════════╝

local Players                = game:GetService("Players")
local RunService             = game:GetService("RunService")
local UserInputService       = game:GetService("UserInputService")
local TweenService           = game:GetService("TweenService")
local ProximityPromptService = game:GetService("ProximityPromptService")
local PathfindingService     = game:GetService("PathfindingService")
local StatsService           = game:GetService("Stats")

local lp     = Players.LocalPlayer
local camera = workspace.CurrentCamera
local pg     = lp:WaitForChild("PlayerGui")

-- re-execução: descarrega a instância anterior antes de subir a nova
local env = (getgenv and getgenv()) or _G
if env.VANTA_UNLOAD then pcall(env.VANTA_UNLOAD) end

local alive = true
local conns = {}
local function bind(signal, fn)
    local c = signal:Connect(fn)
    conns[#conns + 1] = c
    return c
end

local sg       -- ScreenGui
local win      -- janela principal
local unload   -- definida antes da GUI

-- funções de executor (nil se o executor não tiver)
local fireprompt = fireproximityprompt
local fireclick  = fireclickdetector
local fireSignal = firesignal
local getConns   = getconnections
local fireTouch  = firetouchinterest
local m1press    = mouse1press
local m1release  = mouse1release

local vim   -- VirtualInputManager (clique real)
pcall(function() vim = game:GetService("VirtualInputManager") end)

-- ══════════════════════════════════════
-- CONFIG
-- ══════════════════════════════════════
local cfg = {
    input = {                  -- como o clique é enviado
        touch = UserInputService.TouchEnabled,   -- celular: clique SEMPRE por toque
    },
    yield = {                  -- o script larga a câmera/personagem quando VOCÊ assume
        camera = 0.35,         -- s sem mirar depois de você arrastar a câmera
        flee   = true,         -- se você anda pra longe do Rake, solta a mira
    },
    stick = {                  -- TRIGGERBOT: você mira, ele bate. Não mexe em câmera nem personagem.
        enabled   = true,      -- liga sozinho ao segurar o stick
        range     = 10,        -- studs — só bate dentro desse raio
        hitRadius = 3.5,       -- studs: "tamanho" do Rake pra decidir se você está mirando nele
        minCone   = 8,         -- graus: tolerância mínima da sua mira (de longe)
        maxCone   = 35,        -- graus: tolerância máxima (de perto o Rake ocupa mais da tela)
        minDelay  = 0.05,      -- delay mínimo antes do swing (humaniza)
        maxDelay  = 0.12,      -- delay máximo
        cooldown  = 0.6,       -- tempo entre swings
    },
    uv = {
        enabled   = true,      -- liga sozinha ao segurar a UV perto do Rake
        range     = 25,        -- studs — só ativa dentro desse raio
        face      = true,      -- gira o personagem pro Rake (só parado)
        useHead   = true,      -- mira na CABEÇA (mais dano), um pouco acima dela
        headLift  = 0.5,       -- studs acima da Head
        aimOffset = 2.2,       -- studs acima do HRP se o Rake não tiver Head
        lead      = 0.06,
        smooth    = 14,        -- velocidade da câmera (1/s)
        retry     = 1.0,       -- s entre tentativas de religar (superaquecimento)
    },
    tracker = {
        enabled   = false,     -- troca "Lost signal" pela distância real
    },
    flare = {
        enabled   = false,
        match     = { "flare" },
        color     = Color3.fromRGB(255, 140, 40),
    },
    sense = {                  -- réplica do gamepass Sixth Sense: scraps brilham perto
        enabled   = false,
        match     = { "scrap" },
        exclude   = { "spawn" },
        radius    = 90,        -- studs: só brilha dentro desse raio
        color     = Color3.fromRGB(255, 215, 60),
    },
    supply = {
        esp         = false,
        strong      = { "supply", "airdrop", "lootbox", "loot box" },
        weak        = { "crate" },  -- só conta se tiver prompt/clique (ou surgir em runtime)
        color       = Color3.fromRGB(80, 200, 255),
        lootRadius  = 30,      -- pegou item a até X studs da caixa -> caixa sai do ESP
        landedAfter = 0.4,     -- s parada = caixa pousou
        guiRadius   = 45,      -- só procura tela de escolha perto da caixa
    },
    open = {
        enabled = false,       -- prompt da caixa vira instantâneo e abre sozinho (sem aumentar alcance)
        range   = 16,
    },
    sniper = {
        enabled     = false,
        walk        = false,   -- opt-in: ANDA até a caixa, pega, volta andando (sem teleporte)
        rakeSafe    = 40,      -- studs: não anda até a caixa se o Rake estiver mais perto que isso
        maxTries    = 80,      -- ~10s de tentativas por caixa (depois de chegar)
        returnAfter = 6,       -- s depois de chegar: volta ao ponto de origem
        items       = { uv = true, stick = true, vest = false, tracker = false, aid = false, vit = false },
    },
    farm = {                   -- coleta scraps ANDANDO (scrap -> pontos no Shop)
        enabled        = false,
        dwell          = 0.35, -- s parado em cima de cada scrap
        rakeSafe       = 45,   -- studs: não vai atrás de scrap perto do Rake
        pauseNearRake  = 60,   -- studs: se o Rake chegar nisso, para e volta andando
        skipFor        = 90,   -- s: ignora scrap que não deu pra coletar
        returnWhenDone = true, -- volta ao ponto inicial (andando) quando acabar
    },
}

-- A lanterna comum NÃO entra: só o item da UV.
local STICK_NAMES = { "stun", "stick", "baton" }
local UV_NAMES    = { "uv", "ultraviolet" }

-- itens da caixa, em ordem de prioridade (raro primeiro)
local ITEMS = {
    { id = "uv",      label = "UV Lamp",    kw = { "uvlamp", "uvlight", "uvflash", "ultraviolet", "uv" } },
    { id = "stick",   label = "Stun Stick", kw = { "stun", "stick", "baton" } },
    { id = "vest",    label = "Vest",       kw = { "vest" } },
    { id = "tracker", label = "Tracker",    kw = { "tracker" } },
    { id = "aid",     label = "First Aid",  kw = { "first aid", "firstaid", "first-aid", "medkit", "med kit" } },
    { id = "vit",     label = "Vitamins",   kw = { "vitamin" } },
}
local ITEM_INDEX = {}
for i, it in ipairs(ITEMS) do ITEM_INDEX[it.id] = i end

-- ══════════════════════════════════════
-- HELPERS
-- ══════════════════════════════════════
local function hasAny(low, list)
    for _, p in ipairs(list) do
        if low:find(p, 1, true) then return true end
    end
    return false
end

local function kwMatch(low, kw)
    if kw == "uv" then   -- "uv" só como palavra (evita falso positivo dentro de outras)
        return (" " .. low .. " "):find("[^%a]uv[^%a]") ~= nil
    end
    return low:find(kw, 1, true) ~= nil
end

local function itemFor(text)
    local low = text:lower()
    for _, it in ipairs(ITEMS) do
        for _, kw in ipairs(it.kw) do
            if kwMatch(low, kw) then return it.id end
        end
    end
    return nil
end

local function matchesAny(name, list)
    return hasAny(name:lower(), list)
end

local function rakeValid(m)
    if not (m and m.Parent) then return false end
    local hrp = m:FindFirstChild("HumanoidRootPart")
    local hum = m:FindFirstChildOfClass("Humanoid")
    return hrp ~= nil and hum ~= nil and hum.Health > 0
end

local function isRakeModel(v)
    return v:IsA("Model")
        and v.Name:lower():find("rake", 1, true) ~= nil
        and not Players:GetPlayerFromCharacter(v)
        and rakeValid(v)
end

-- Rake em cache. A BUSCA fica numa thread própria (ver LOOPS): varrer o workspace
-- inteiro dentro do Heartbeat dava soluço de frame (o "travar").
local rakeModel

local function getRake()
    if rakeModel and rakeValid(rakeModel) then
        return rakeModel, rakeModel.HumanoidRootPart
    end
    return nil, nil
end

local function getEquippedTool()
    local char = lp.Character
    if not char then return nil end
    for _, v in ipairs(char:GetChildren()) do
        if v:IsA("Tool") then
            return v
        end
    end
    return nil
end

local function distTo(a, b)
    return (a.Position - b.Position).Magnitude
end

-- ping (ms), atualizado 1x/s — usado pra antecipar o movimento do Rake
local pingMs, pingAt = 80, 0
local function getPing()
    local now = os.clock()
    if now - pingAt > 1 then
        pingAt = now
        pcall(function()
            pingMs = StatsService.Network.ServerStatsItem["Data Ping"]:GetValue()
        end)
    end
    return pingMs
end

-- ponto de mira da UV (c = cfg.uv): Head + headLift se useHead e existir,
-- senão HRP + aimOffset; com antecipação (lead base + metade do ping:
-- o Rake que a gente vê está atrasado em relação ao servidor)
local function getTargetPoint(rake, hrp, c)
    local base
    if c.useHead then
        local head = rake:FindFirstChild("Head")
        if head and head:IsA("BasePart") then
            base = head.Position + Vector3.new(0, c.headLift or 0, 0)
        end
    end
    base = base or (hrp.Position + Vector3.new(0, c.aimOffset, 0))
    local ok, vel = pcall(function() return hrp.AssemblyLinearVelocity end)
    if ok and vel then base = base + vel * (c.lead + getPing() / 2000) end
    return base
end

-- ângulo (graus) entre pra onde a câmera aponta e o ponto
local function aimError(aimPos)
    local cf  = camera.CFrame
    local dir = aimPos - cf.Position
    if dir.Magnitude < 1e-3 then return 0 end
    local dot = math.clamp(cf.LookVector:Dot(dir.Unit), -1, 1)
    return math.deg(math.acos(dot))
end

-- câmera suave independente de FPS (rate em 1/s)
local function aimAt(aimPos, rate, dt)
    local cf  = camera.CFrame
    local dir = aimPos - cf.Position
    if dir.Magnitude < 0.5 then return end
    if math.abs(dir.Unit.Y) > 0.995 then return end   -- olhando reto pra cima/baixo: lookAt quebra
    local alpha = 1 - math.exp(-rate * math.clamp(dt, 0, 0.1))
    camera.CFrame = cf:Lerp(CFrame.lookAt(cf.Position, aimPos), alpha)
end

-- gira só o yaw do personagem pro alvo; só escreve se o erro passar de ~3°
-- (posição não muda, movimento não é afetado)
local function faceTarget(charHRP, aimPos)
    local p    = charHRP.Position
    local want = Vector3.new(aimPos.X - p.X, 0, aimPos.Z - p.Z)
    if want.Magnitude < 0.5 then return end
    want = want.Unit
    local look = charHRP.CFrame.LookVector
    local cur  = Vector3.new(look.X, 0, look.Z)
    if cur.Magnitude > 0.01 and cur.Unit:Dot(want) > 0.9986 then return end
    pcall(function() charHRP.CFrame = CFrame.lookAt(p, p + want) end)
end

-- ══════════════════════════════════════
-- MOVIMENTO (Auto Scrap / Sniper)
-- Sem teleporte: PivotTo/CFrame de longe é o que o anti-cheat do jogo pega
-- (flag -> te mata). Aqui o personagem ANDA: PathfindingService + Humanoid:MoveTo,
-- na velocidade normal. Para se o Rake chegar perto, se você assumir o analógico
-- ou se ficar preso. Uma coisa andando por vez (moveOwner).
-- ══════════════════════════════════════
local moveOwner = nil

local function flat(v) return Vector3.new(v.X, 0, v.Z) end

-- retorna: chegou?, ocupado (outro módulo está andando)?
local function walkTo(owner, target, stopDist, timeout, abortFn, rakeSafe)
    if moveOwner and moveOwner ~= owner then return false, true end

    local ch  = lp.Character
    local hum = ch and ch:FindFirstChildOfClass("Humanoid")
    local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
    if not hum or not hrp or hum.Health <= 0 then return false, false end

    moveOwner = owner
    local t0 = os.clock()

    local function stop()
        pcall(function() hum:MoveTo(hrp.Position) end)
        moveOwner = nil
    end

    local function aborted()
        if not alive or hum.Health <= 0 or not hrp.Parent then return true end
        if os.clock() - t0 > timeout then return true end
        if abortFn and abortFn() then return true end
        if rakeSafe then
            local _, rh = getRake()
            if rh and (rh.Position - hrp.Position).Magnitude < rakeSafe then return true end
        end
        return false
    end

    if aborted() then
        stop()
        return false, false
    end

    local waypoints
    local path = PathfindingService:CreatePath({ AgentRadius = 2.5, AgentHeight = 5, AgentCanJump = true })
    local okc  = pcall(function() path:ComputeAsync(hrp.Position, target) end)
    if okc and path.Status == Enum.PathStatus.Success then
        waypoints = path:GetWaypoints()
    else
        waypoints = { { Position = target, Action = Enum.PathWaypointAction.Walk } }
    end

    local reached, overrideSince = false, nil
    local startIdx = (#waypoints > 1) and 2 or 1   -- o ponto 1 é onde já estamos

    for i = startIdx, #waypoints do
        local wp = waypoints[i]
        if wp.Action == Enum.PathWaypointAction.Jump then hum.Jump = true end

        local wt0              = os.clock()
        local lastPos, lastChk = hrp.Position, os.clock()

        while true do
            if aborted() then
                stop()
                return false, false
            end

            if flat(target - hrp.Position).Magnitude <= stopDist then
                reached = true
                break
            end

            local toWp = flat(wp.Position - hrp.Position)
            if toWp.Magnitude < 3 then break end

            -- você mexeu no analógico contra a direção: solta o controle
            local md = hum.MoveDirection
            if md.Magnitude > 0.1 and md:Dot(toWp.Unit) < -0.2 then
                overrideSince = overrideSince or os.clock()
                if os.clock() - overrideSince > 0.4 then
                    stop()
                    return false, false
                end
            else
                overrideSince = nil
            end

            -- preso: pula; se continuar preso, passa pro próximo ponto
            if os.clock() - lastChk > 1 then
                if (hrp.Position - lastPos).Magnitude < 1 then hum.Jump = true end
                lastPos, lastChk = hrp.Position, os.clock()
            end
            if os.clock() - wt0 > 4 then break end

            hum:MoveTo(wp.Position)   -- re-emite (MoveTo expira)
            task.wait(0.1)
        end

        if reached then break end
    end

    local ok = reached or flat(target - hrp.Position).Magnitude <= stopDist + 1.5
    stop()
    return ok, false
end

-- ══════════════════════════════════════
-- PRIORIDADE DO JOGADOR
-- A mira da UV larga a câmera e o personagem quando VOCÊ assume:
--   • você arrastou a câmera (metade direita da tela / mouse) -> cfg.yield.camera s
--   • você está andando pra LONGE do Rake -> solta a mira (fugir tem prioridade)
-- ══════════════════════════════════════
local lastUserCam = 0

bind(UserInputService.InputChanged, function(inp)
    local mag = math.abs(inp.Delta.X) + math.abs(inp.Delta.Y)
    if mag <= 2 then return end   -- o toque virtual parado (Delta 0) não conta
    local t = inp.UserInputType
    if t == Enum.UserInputType.MouseMovement
        or (t == Enum.UserInputType.Touch and inp.Position.X > camera.ViewportSize.X * 0.5) then
        lastUserCam = os.clock()
    end
end)

-- retorna: devo largar a mira?, você está andando?
local function steering(charHRP, rakeHRP, hum)
    local moving = hum ~= nil and hum.MoveDirection.Magnitude > 0.1
    if os.clock() - lastUserCam < cfg.yield.camera then return true, moving end
    if cfg.yield.flee and moving then
        local to = flat(rakeHRP.Position - charHRP.Position)
        if to.Magnitude > 0.5 and hum.MoveDirection:Dot(to.Unit) < -0.35 then
            return true, moving
        end
    end
    return false, moving
end

-- ══════════════════════════════════════
-- INPUT REAL
-- Tool:Activate() só dispara o evento LOCAL — o servidor não recebe o clique.
-- No CELULAR o clique vai como TOQUE (SendTouchEvent) e NUNCA cai pro mouse:
-- evento de mouse faz o Roblox trocar pros controles de teclado/mouse e o
-- analógico para de valer. O toque cai num ponto à direita da tela (fora da
-- janela do script, longe do analógico e do botão de pulo). No PC usa mouse.
-- Activate só como último recurso.
-- ══════════════════════════════════════
local TOUCH_ID  = 9
local heldVia   = nil   -- "touch" | "mouse" enquanto o botão está apertado
local heldSince = 0

local function viewPoint(fx, fy)
    local vs = camera.ViewportSize
    return math.floor(vs.X * fx), math.floor(vs.Y * fy)
end

local function sendTouch(down)
    if not vim then return false end
    local x, y = viewPoint(0.80, 0.45)
    return (pcall(function()
        vim:SendTouchEvent(TOUCH_ID, down and 0 or 2, x, y)
    end))
end

local function sendMouse(down)
    local x, y = viewPoint(0.5, 0.5)
    if vim then
        local ok = pcall(function()
            vim:SendMouseButtonEvent(x, y, 0, down, game, 0)
        end)
        if ok then return true end
    end
    local fn = down and m1press or m1release
    if fn then
        return (pcall(fn)) and true or false
    end
    return false
end

local function mouseButton(down)
    if down then
        heldSince = os.clock()
        if cfg.input.touch then
            if sendTouch(true) then
                heldVia = "touch"
                return true
            end
            if UserInputService.TouchEnabled then
                return false   -- celular: nunca cai pro mouse (trava o analógico)
            end
        end
        heldVia = "mouse"
        return sendMouse(true)
    end
    local via = heldVia
    heldVia = nil
    if via == "touch" then return sendTouch(false) end
    if via == "mouse" then return sendMouse(false) end
    return true   -- nada apertado
end

-- mantém o toque "vivo" enquanto segura (UV)
local function inputHold()
    if heldVia ~= "touch" or not vim then return end
    local x, y = viewPoint(0.80, 0.45)
    pcall(function() vim:SendTouchEvent(TOUCH_ID, 1, x, y) end)
end

local function toolDown(tool)
    if not mouseButton(true) then
        pcall(function() tool:Activate() end)
    end
end

local function toolUp(tool)
    if not mouseButton(false) then
        pcall(function() if tool then tool:Deactivate() end end)
    end
end

local function clickOnce(tool)
    toolDown(tool)
    task.wait(0.05)
    toolUp(tool)
end

-- ══════════════════════════════════════
-- STUNSTICK TRIGGERBOT
-- Triggerbot de verdade: NÃO mira. Você aponta a câmera pro Rake e, com o stick
-- equipado e o Rake no range, ele bate por você. Não mexe na câmera nem no
-- personagem, então não atrapalha o movimento. De perto o cone de acerto é maior
-- (o Rake ocupa mais da tela); de longe fica mais apertado.
-- ══════════════════════════════════════
local stickCD = false

local function tryStick(tool, rakeHRP, charHRP)
    local c = cfg.stick
    if not c.enabled or stickCD then return end

    local d = distTo(charHRP, rakeHRP)
    if d > c.range then return end

    -- só bate se VOCÊ está mirando no Rake (câmera apontada pra ele)
    local cone = math.clamp(math.deg(math.atan(c.hitRadius / math.max(d, 1))), c.minCone, c.maxCone)
    if aimError(rakeHRP.Position) > cone then return end

    stickCD = true
    local delay = c.minDelay + math.random() * (c.maxDelay - c.minDelay)
    task.delay(delay, function()
        -- reconfere na hora do golpe: se você virou pra outro lado ou o Rake saiu, não bate
        if alive and tool.Parent == lp.Character
            and rakeHRP.Parent and charHRP.Parent
            and distTo(charHRP, rakeHRP) <= c.range + 2
            and aimError(rakeHRP.Position) <= cone * 1.5 then
            clickOnce(tool)
        end
        task.wait(c.cooldown)
        stickCD = false
    end)
end

-- ══════════════════════════════════════
-- UV TRIGGERBOT
-- Ativa sozinho: UV equipada + Rake no range. Só segurar o item.
-- Mira na cabeça (um pouco acima) e segura o toque/botão enquanto o Rake está
-- no range; solta ao sair. Se a luz da UV desligar (superaquecimento), solta e
-- aperta de novo a cada `retry` s. A mira cede quando você assume (ver acima).
-- ══════════════════════════════════════
local uvHeld      = false
local uvHeldSince = 0
local lastUvTry   = 0
local lastUvHold  = 0

local function uvLightOn(tool)
    local l = tool:FindFirstChildWhichIsA("Light", true)
    if l then return l.Enabled end
    return nil   -- sem Light no item: estado desconhecido
end

local function uvRelease(tool)
    if not uvHeld then return end
    uvHeld = false
    toolUp(tool)
end

local function tryUV(tool, rake, rakeHRP, charHRP, dt, hum)
    local c = cfg.uv
    if not c.enabled then
        uvRelease(tool)
        return
    end

    local d = distTo(charHRP, rakeHRP)
    if d > c.range then
        uvRelease(tool)
        return
    end

    local yielded, moving = steering(charHRP, rakeHRP, hum)
    if not yielded then
        local aimPos = getTargetPoint(rake, rakeHRP, c)
        aimAt(aimPos, c.smooth, dt)
        if c.face and not moving then faceTarget(charHRP, aimPos) end
    end

    local now = os.clock()
    if not uvHeld then
        uvHeld      = true
        uvHeldSince = now
        lastUvTry   = now
        lastUvHold  = now
        toolDown(tool)
    else
        if now - lastUvHold >= 0.25 then
            lastUvHold = now
            inputHold()
        end
        if uvLightOn(tool) == false
            and now - uvHeldSince > 0.3
            and now - lastUvTry >= c.retry then
            -- luz apagou (superaquecimento): solta e aperta de novo
            lastUvTry = now
            toolUp(tool)
            task.delay(0.08, function()
                if alive and uvHeld and tool.Parent == lp.Character then
                    toolDown(tool)
                end
            end)
        end
    end
end

-- ══════════════════════════════════════
-- LOOP PRINCIPAL
-- ══════════════════════════════════════
local debugPrinted = {}
local baseWS, wsWarned = nil, {}

bind(RunService.Heartbeat, function(dt)
    -- trava de segurança: botão/toque virtual nunca fica preso apertado
    if heldVia and not uvHeld and os.clock() - heldSince > 0.6 then
        mouseButton(false)
    end

    local char = lp.Character
    if not char then
        uvRelease(nil)
        return
    end
    local charHRP = char:FindFirstChild("HumanoidRootPart")
    local hum     = char:FindFirstChildOfClass("Humanoid")
    if not charHRP or (hum and hum.Health <= 0) then
        uvRelease(nil)
        return
    end

    local tool = getEquippedTool()

    -- diagnóstico: se o PRÓPRIO JOGO reduz sua velocidade ao usar o item, avisa
    if hum then
        local ws = hum.WalkSpeed
        if not (uvHeld or stickCD) then
            if ws > 0 then baseWS = ws end
        elseif baseWS and ws < baseWS * 0.5 then
            local nm = tool and tool.Name or "item"
            if not wsWarned[nm] then
                wsWarned[nm] = true
                print(string.format("[VANTA] %s: o PRÓPRIO JOGO reduziu sua WalkSpeed ao usar (%.0f -> %.0f). Isso não vem do script.", nm, baseWS, ws))
            end
        end
    end

    local rake, rakeHRP = getRake()

    if tool and not debugPrinted[tool.Name] then
        debugPrinted[tool.Name] = true
        print("[VANTA] Tool equipada detectada: " .. tool.Name)
    end

    if not rake or not rakeHRP or not tool then
        uvRelease(tool)
        return
    end

    local isStick = matchesAny(tool.Name, STICK_NAMES)
    local isUV    = matchesAny(tool.Name, UV_NAMES)

    if isStick then
        tryStick(tool, rakeHRP, charHRP)
    end

    if isUV then
        tryUV(tool, rake, rakeHRP, charHRP, dt, hum)
    else
        uvRelease(tool)   -- trocou de item: ao voltar pra UV ela ativa de novo
    end
end)

-- ══════════════════════════════════════
-- TRACKER — distância real do Rake
-- Acha o texto do Tracker pelo CONTEÚDO, não por nome:
--   "signal" sem número  -> tela sem sinal (ex.: "Lost signal")
--   número + "studs"     -> leitura do jogo (fica intacta)
-- ══════════════════════════════════════
local trackerLabels = {}   -- [label] = conexão do GetPropertyChangedSignal
local trackerTpl    = {}   -- [label] = { prefixo, sufixo } aprendido do texto do jogo
local trackerOurs   = {}   -- [label] = último texto que NÓS escrevemos

local function isLostText(low)
    return low:find("signal", 1, true) ~= nil and low:find("%d") == nil
end

local function isStudsText(low)
    return low:find("studs", 1, true) ~= nil and low:find("%d") ~= nil
end

local function trackerCount()
    local n = 0
    for _ in pairs(trackerLabels) do n += 1 end
    return n
end

local function currentDistance()
    local char = lp.Character
    local chrp = char and char:FindFirstChild("HumanoidRootPart")
    local _, rhrp = getRake()
    if chrp and rhrp then
        return (rhrp.Position - chrp.Position).Magnitude
    end
    return nil
end

local function writeDistance(lbl)
    local d = currentDistance()
    if not d then return end
    local tpl     = trackerTpl[lbl] or { "", " studs" }
    local newText = tpl[1] .. tostring(math.floor(d + 0.5)) .. tpl[2]
    trackerOurs[lbl] = newText
    if lbl.Text ~= newText then lbl.Text = newText end
end

local function patchTracker(lbl, fromSignal)
    if not (alive and cfg.tracker.enabled and lbl.Parent) then return end
    local text = lbl.Text

    if text == trackerOurs[lbl] then
        if not fromSignal then writeDistance(lbl) end   -- mantém o número ao vivo
        return
    end

    local low = text:lower()
    if isStudsText(low) then
        local s, e = text:find("%d[%d%.]*")
        if s then
            trackerTpl[lbl] = { text:sub(1, s - 1), text:sub(e + 1) }
        end
    elseif isLostText(low) then
        writeDistance(lbl)
    end
end

local function registerTracker(lbl)
    if trackerLabels[lbl] then return end
    trackerLabels[lbl] = lbl:GetPropertyChangedSignal("Text"):Connect(function()
        patchTracker(lbl, true)
    end)
    print("[VANTA] Tracker encontrado: " .. lbl:GetFullName())
    patchTracker(lbl)
end

local espFolder  -- criado na seção de ESP; exposto aqui pra scanRoot ignorar

local function scanRoot(root, chunked)
    local n = 0
    for _, d in ipairs(root:GetDescendants()) do
        if not alive then return end
        if chunked then
            n += 1
            if n % 3000 == 0 then task.wait() end   -- varredura do mapa sem travar
        end
        if (d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox"))
            and not trackerLabels[d]
            and not (sg and d:IsDescendantOf(sg))
            and not (espFolder and d:IsDescendantOf(espFolder)) then
            local low = d.Text:lower()
            if isLostText(low) or isStudsText(low) then
                registerTracker(d)
            end
        end
    end
end

local lastWide = 0
local function scanTracker()
    local roots = {
        lp:FindFirstChild("PlayerGui"),
        lp.Character,
        lp:FindFirstChild("Backpack"),
        workspace.CurrentCamera,
    }
    for i = 1, 4 do
        if roots[i] then scanRoot(roots[i], false) end
    end
    if trackerCount() == 0 and os.clock() - lastWide >= 4 then
        lastWide = os.clock()
        scanRoot(workspace, true)
    end
end

bind(RunService.RenderStepped, function()
    for lbl, conn in pairs(trackerLabels) do
        if lbl.Parent then
            patchTracker(lbl)
        else
            pcall(function() conn:Disconnect() end)
            trackerLabels[lbl] = nil
            trackerTpl[lbl]    = nil
            trackerOurs[lbl]   = nil
        end
    end
end)

-- ESP
espFolder = Instance.new("Folder")
espFolder.Name = "VantaEsp"
local okParent = pcall(function()
    espFolder.Parent = (gethui and gethui()) or game:GetService("CoreGui")
end)
if not okParent or not espFolder.Parent then
    espFolder.Parent = pg
end

local function isThing(inst)
    return inst:IsA("Tool") or inst:IsA("Model") or inst:IsA("BasePart")
end

local function primaryPart(inst)
    if inst:IsA("BasePart") then return inst end
    if inst:IsA("Tool") then
        local h = inst:FindFirstChild("Handle")
        if h and h:IsA("BasePart") then return h end
    end
    if inst:IsA("Model") and inst.PrimaryPart then return inst.PrimaryPart end
    return inst:FindFirstChildWhichIsA("BasePart", true)
end

local kinds = {}

local function makeKind(def)
    local K = { def = def, items = {}, scanned = false, logged = false }

    function K.remove(inst)
        local e = K.items[inst]
        if not e then return end
        K.items[inst] = nil
        pcall(function() e.hl:Destroy() end)
        pcall(function() e.bb:Destroy() end)
    end

    function K.clear()
        for inst in pairs(K.items) do
            K.remove(inst)
        end
    end

    function K.add(inst)
        if K.items[inst] then return end

        local hl = Instance.new("Highlight")
        hl.Adornee             = inst
        hl.FillColor           = def.color
        hl.OutlineColor        = Color3.new(1, 1, 1)
        hl.FillTransparency    = 0.55
        hl.OutlineTransparency = 0
        hl.DepthMode           = Enum.HighlightDepthMode.AlwaysOnTop
        hl.Enabled             = false
        hl.Parent              = espFolder

        local bb = Instance.new("BillboardGui")
        bb.Size        = UDim2.new(0, 170, 0, 22)
        bb.StudsOffset = Vector3.new(0, 2.5, 0)
        bb.AlwaysOnTop = true
        bb.Enabled     = false
        bb.Adornee     = primaryPart(inst)
        bb.Parent      = espFolder

        local txt = Instance.new("TextLabel", bb)
        txt.Size                   = UDim2.new(1, 0, 1, 0)
        txt.BackgroundTransparency = 1
        txt.TextColor3             = def.color
        txt.TextStrokeTransparency = 0.4
        txt.Font                   = Enum.Font.GothamBold
        txt.TextSize               = 13
        txt.Text                   = def.label or inst.Name

        K.items[inst] = { hl = hl, bb = bb, txt = txt }

        if def.logAdd and (def.logAdd ~= "first" or not K.logged) then
            K.logged = true
            print("[VANTA] " .. (def.label or "ESP") .. " detectado: " .. inst:GetFullName())
        end
    end

    function K.consider(inst, dynamic)
        if K.items[inst] then return end
        if not def.match(inst, dynamic) then return end

        local ch = lp.Character
        if ch and inst:IsDescendantOf(ch) then return end

        local p = inst.Parent
        while p and p ~= workspace do
            if K.items[p] then return end
            p = p.Parent
        end
        K.add(inst)
    end

    function K.scan()
        local n = 0
        for _, d in ipairs(workspace:GetDescendants()) do
            if not (alive and def.enabled()) then return end
            n += 1
            if n % 4000 == 0 then task.wait() end
            K.consider(d, false)
        end
    end

    kinds[#kinds + 1] = K
    return K
end

local function syncKind(K)
    if K.def.enabled() then
        if not K.scanned then
            K.scanned = true
            task.spawn(K.scan)
        end
    else
        K.scanned = false
        K.clear()
    end
end

local looted = setmetatable({}, { __mode = "k" })

local function hasInteractable(inst)
    return inst:FindFirstChildWhichIsA("ProximityPrompt", true) ~= nil
        or inst:FindFirstChildWhichIsA("ClickDetector", true) ~= nil
end

local flareKind = makeKind({
    enabled = function() return cfg.flare.enabled end,
    color   = cfg.flare.color,
    logAdd  = true,
    match   = function(inst)
        return isThing(inst) and hasAny(inst.Name:lower(), cfg.flare.match)
    end,
})

local senseKind = makeKind({
    enabled = function() return cfg.sense.enabled or cfg.farm.enabled end,
    show    = function() return cfg.sense.enabled end,
    color   = cfg.sense.color,
    label   = "Scrap",
    logAdd  = "first",
    radius  = function() return cfg.sense.radius end,
    match   = function(inst)
        if not (inst:IsA("Model") or inst:IsA("BasePart")) then return false end
        local n = inst.Name:lower()
        if hasAny(n, cfg.sense.exclude) then return false end
        if hasAny(n, cfg.sense.match) then return true end
        local p = inst.Parent
        if p and p ~= workspace and (p:IsA("Folder") or p:IsA("Model")) then
            local pn = p.Name:lower()
            return hasAny(pn, cfg.sense.match) and not hasAny(pn, cfg.sense.exclude)
        end
        return false
    end,
})

local supplyKind = makeKind({
    enabled = function() return cfg.supply.esp or cfg.open.enabled or cfg.sniper.enabled end,
    show    = function() return cfg.supply.esp end,
    color   = cfg.supply.color,
    label   = "Caixa",
    logAdd  = true,
    dead    = function(inst) return looted[inst] == true end,
    match   = function(inst, dynamic)
        if looted[inst] then return false end
        if not (inst:IsA("Model") or inst:IsA("BasePart")) then return false end
        local n = inst.Name:lower()
        if hasAny(n, cfg.supply.strong) then return true end
        if hasAny(n, cfg.supply.weak) then
            return hasInteractable(inst) or (dynamic and not workspace.StreamingEnabled)
        end
        return false
    end,
})

bind(workspace.DescendantAdded, function(d)
    for _, K in ipairs(kinds) do
        if K.def.enabled() then K.consider(d, true) end
    end
    if supplyKind.def.enabled() and (d:IsA("ProximityPrompt") or d:IsA("ClickDetector")) then
        local m = d.Parent
        for _ = 1, 4 do
            if not m or m == workspace then break end
            if m:IsA("Model") or m:IsA("BasePart") then supplyKind.consider(m, false) end
            m = m.Parent
        end
    end
end)

local function tickKinds()
    local ch   = lp.Character
    local chrp = ch and ch:FindFirstChild("HumanoidRootPart")
    for _, K in ipairs(kinds) do
        local def = K.def
        if def.enabled() then
            local showAll = (not def.show) or def.show()
            local radius  = def.radius and def.radius()
            for inst, e in pairs(K.items) do
                if not inst:IsDescendantOf(workspace)
                    or (ch and inst:IsDescendantOf(ch))
                    or (def.dead and def.dead(inst)) then
                    K.remove(inst)
                else
                    local part = primaryPart(inst)
                    if part then
                        if e.bb.Adornee ~= part then e.bb.Adornee = part end
                        local dist = chrp and (part.Position - chrp.Position).Magnitude
                        local vis  = showAll and (radius == nil or (dist ~= nil and dist <= radius))
                        vis = vis and true or false
                        if e.hl.Enabled ~= vis then
                            e.hl.Enabled = vis
                            e.bb.Enabled = vis
                        end
                        if vis and dist then
                            e.txt.Text = string.format("%s · %d studs",
                                def.label or inst.Name, math.floor(dist + 0.5))
                        end
                    end
                end
            end
        end
    end
end

-- CAIXA DE SUPRIMENTOS
local crateState = setmetatable({}, { __mode = "k" })

-- viagem do sniper (andando): de onde saiu, se está andando, quando terminou
local sniperOrigin = nil   -- Vector3
local sniperTrip   = false
local sniperDoneAt = 0

local function markLooted(crate)
    looted[crate] = true
    supplyKind.remove(crate)
end

-- volta andando ao ponto de origem
local function sniperReturn()
    if not sniperOrigin or sniperTrip then return end
    local o = sniperOrigin
    sniperOrigin = nil
    sniperTrip   = true
    task.spawn(function()
        walkTo("sniper", o, 4, 40, nil, nil)
        sniperTrip   = false
        sniperDoneAt = os.clock()
    end)
end

local function crateInteractables(crate)
    local list = {}
    for _, d in ipairs(crate:GetDescendants()) do
        if d:IsA("ProximityPrompt") or d:IsA("ClickDetector") then
            list[#list + 1] = d
        end
    end
    return list
end

local function itemOfInteractable(d, crate)
    if d:IsA("ProximityPrompt") then
        local id = itemFor(d.ObjectText .. " " .. d.ActionText)
        if id then return id end
    end
    local p = d.Parent
    while p do
        local id = itemFor(p.Name)
        if id then return id end
        if p == crate then break end
        p = p.Parent
    end
    return nil
end

local promptTries = setmetatable({}, { __mode = "k" })

-- distância do personagem até o prompt/clique
local function interactableDist(d)
    local ch  = lp.Character
    local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
    if not hrp then return nil end
    local p = d.Parent
    local pos
    if p and p:IsA("Attachment") then
        pos = p.WorldPosition
    elseif p and p:IsA("BasePart") then
        pos = p.Position
    elseif p then
        local pp = primaryPart(p)
        pos = pp and pp.Position
    end
    if not pos then return nil end
    return (pos - hrp.Position).Magnitude
end

-- Só dispara se você está DENTRO do alcance real do prompt/clique. Aumentar o
-- MaxActivationDistance e disparar de longe é checado pelo servidor em vários
-- jogos (flag -> te mata), então o alcance nunca é alterado.
local function fireInteractable(d)
    local dist = interactableDist(d)
    local maxd = d.MaxActivationDistance or 10
    if not dist or dist > maxd + 2 then return false end

    if d:IsA("ProximityPrompt") then
        pcall(function()
            d.HoldDuration        = 0
            d.RequiresLineOfSight = false
        end)
        local n = (promptTries[d] or 0) + 1
        promptTries[d] = n
        if fireprompt and n % 2 == 1 then
            pcall(fireprompt, d)
        else
            pcall(function()
                d:InputHoldBegin()
                task.wait(0.1)
                d:InputHoldEnd()
            end)
        end
    else
        if fireclick then pcall(fireclick, d) end
    end
    return true
end

local function isCratePrompt(p)
    for crate in pairs(supplyKind.items) do
        if p:IsDescendantOf(crate) then return true end
    end
    local txt = (p.ObjectText .. " " .. p.ActionText):lower()
    if hasAny(txt, { "crate", "supply", "drop", "loot" }) then return true end
    local a = p.Parent
    for _ = 1, 6 do
        if not a or a == workspace then break end
        local n = a.Name:lower()
        if hasAny(n, cfg.supply.strong) or hasAny(n, cfg.supply.weak) then return true end
        a = a.Parent
    end
    return false
end

local promptSeen, promptLogs = {}, 0
local lastAuto = setmetatable({}, { __mode = "k" })

bind(ProximityPromptService.PromptShown, function(p)
    if not (alive and cfg.open.enabled) then return end

    if promptLogs < 25 and not promptSeen[p] then
        promptSeen[p] = true
        promptLogs += 1
        print(string.format("[VANTA] Prompt: %s | Action='%s' Object='%s' Hold=%.2f",
            p:GetFullName(), p.ActionText, p.ObjectText, p.HoldDuration))
    end

    if isCratePrompt(p) and not itemFor(p.ObjectText .. " " .. p.ActionText) then
        pcall(function() p.HoldDuration = 0 end)
        local now = os.clock()
        if now - (lastAuto[p] or 0) >= 1 then
            lastAuto[p] = now
            fireInteractable(p)
        end
    end
end)

local function guiShown(d)
    local p = d
    while p and p ~= pg do
        if p:IsA("GuiObject") and not p.Visible then return false end
        if p:IsA("ScreenGui") and not p.Enabled then return false end
        p = p.Parent
    end
    return true
end

local SHOP_WORDS = { "shop", "merchant", "buy", "sell", "collect" }

local function inShopGui(d)
    local p = d
    while p and p ~= pg do
        if hasAny(p.Name:lower(), SHOP_WORDS) then return true end
        p = p.Parent
    end
    return false
end

local function guiCandidates()
    local out = {}
    for _, d in ipairs(pg:GetDescendants()) do
        if (d:IsA("TextButton") or d:IsA("ImageButton"))
            and not (sg and d:IsDescendantOf(sg)) then
            local id = itemFor(d.Name)
            if not id and d:IsA("TextButton") then id = itemFor(d.Text) end
            if not id then
                for _, c in ipairs(d:GetChildren()) do
                    if c:IsA("TextLabel") then
                        id = itemFor(c.Text)
                        if id then break end
                    end
                end
            end
            if not id and d.Parent then id = itemFor(d.Parent.Name) end
            if id and guiShown(d) and not inShopGui(d) then
                out[#out + 1] = { id = id, obj = d, rank = ITEM_INDEX[id] }
            end
        end
    end
    return out
end

local function clickGui(btn)
    if fireSignal then
        pcall(fireSignal, btn.MouseButton1Down, 0, 0)
        pcall(fireSignal, btn.MouseButton1Click)
        pcall(fireSignal, btn.Activated)
        pcall(fireSignal, btn.MouseButton1Up, 0, 0)
    elseif getConns then
        for _, ev in ipairs({ "MouseButton1Down", "MouseButton1Click", "Activated", "MouseButton1Up" }) do
            pcall(function()
                for _, c in ipairs(getConns(btn[ev])) do c:Fire() end
            end)
        end
    end
end

local function bestPick(cands)
    local best
    for _, c in ipairs(cands) do
        if cfg.sniper.items[c.id] and (not best or c.rank < best.rank) then
            best = c
        end
    end
    return best
end

local function anySniperItem()
    for _, v in pairs(cfg.sniper.items) do
        if v then return true end
    end
    return false
end

local function dumpCrate(crate)
    print("[VANTA] Caixa pousou: " .. crate:GetFullName())
    local n = 0
    for _, d in ipairs(crateInteractables(crate)) do
        n += 1
        if n > 12 then break end
        local extra = ""
        if d:IsA("ProximityPrompt") then
            extra = string.format(" Action='%s' Object='%s' Hold=%.2f", d.ActionText, d.ObjectText, d.HoldDuration)
        end
        print("[VANTA]   " .. d.ClassName .. " em " .. d.Parent:GetFullName() .. extra)
    end
    if n == 0 then
        print("[VANTA]   nenhum ProximityPrompt/ClickDetector dentro da caixa (abertura pode ser por tecla E/remote)")
    end
end

local function sniperAct(crate, part, dist, st, ch)
    if not anySniperItem() then return end
    if st.gaveUp then return end

    local hrp = ch:FindFirstChild("HumanoidRootPart")
    local now = os.clock()

    -- ANDA até a caixa (sem teleporte). Só começa se o Rake estiver longe.
    if cfg.sniper.walk and hrp and dist > 8 and not st.arrived then
        if not st.walking and not sniperTrip and now >= (st.nextWalk or 0) then
            st.walking, st.nextWalk = true, now + 2
            sniperTrip   = true
            sniperDoneAt = now
            local setOrigin = false
            if not sniperOrigin then
                sniperOrigin = hrp.Position
                setOrigin    = true
            end
            task.spawn(function()
                local reached, busy = walkTo("sniper", part.Position, 6, 30,
                    function()
                        return not (cfg.sniper.enabled and cfg.sniper.walk)
                            or looted[crate] or not crate.Parent
                    end,
                    cfg.sniper.rakeSafe)
                st.walking   = false
                sniperTrip   = false
                sniperDoneAt = os.clock()
                if busy then
                    if setOrigin then sniperOrigin = nil end
                elseif reached then
                    st.arrived = true
                else
                    st.walkFails = (st.walkFails or 0) + 1
                    if st.walkFails >= 3 then
                        st.gaveUp = true
                        print("[VANTA] Sniper: não consegui chegar na caixa " .. crate:GetFullName())
                    end
                end
            end)
        end
        return
    end

    st.tries = (st.tries or 0) + 1
    if st.tries > cfg.sniper.maxTries then
        if not st.gaveUp then
            st.gaveUp = true
            print("[VANTA] Sniper: sem sucesso na caixa " .. crate:GetFullName())
            sniperReturn()
        end
        return
    end

    local canOpen = now - (st.lastOpen or 0) >= 1
    local cands   = {}
    local opened  = false

    for _, d in ipairs(crateInteractables(crate)) do
        local id = itemOfInteractable(d, crate)
        if id then
            cands[#cands + 1] = { id = id, obj = d, rank = ITEM_INDEX[id] }
        elseif canOpen then
            opened = true
            fireInteractable(d)
        end
    end
    if opened then st.lastOpen = now end

    local pick = bestPick(cands)
    if pick then
        fireInteractable(pick.obj)
        return
    end

    if dist <= cfg.supply.guiRadius and now - (st.lastGui or 0) >= 0.25 then
        st.lastGui = now
        local g = bestPick(guiCandidates())
        if g then clickGui(g.obj) end
    end
end

local function supplyStep()
    local ch   = lp.Character
    local chrp = ch and ch:FindFirstChild("HumanoidRootPart")
    if not chrp then return end
    local now = os.clock()

    if sniperOrigin and not sniperTrip and now - sniperDoneAt > cfg.sniper.returnAfter then
        sniperReturn()
    end

    local crates = {}
    for crate in pairs(supplyKind.items) do
        crates[#crates + 1] = crate
    end

    for _, crate in ipairs(crates) do
        if not looted[crate] and crate.Parent then
            local part = primaryPart(crate)
            if part then
                local dist = (part.Position - chrp.Position).Magnitude
                local st   = crateState[crate]
                if not st then
                    st = {}
                    crateState[crate] = st
                end

                local y = part.Position.Y
                if st.lastY and math.abs(y - st.lastY) < 0.05 then
                    st.stable = st.stable or now
                else
                    st.stable = nil
                end
                st.lastY = y
                local landed = st.stable ~= nil and (now - st.stable) >= cfg.supply.landedAfter

                if landed and not st.dumped then
                    st.dumped = true
                    dumpCrate(crate)
                end

                if cfg.sniper.enabled and landed then
                    sniperAct(crate, part, dist, st, ch)
                elseif cfg.open.enabled and dist <= cfg.open.range
                    and now - (st.lastOpen or 0) >= 0.5 then
                    st.lastOpen = now
                    for _, d in ipairs(crateInteractables(crate)) do
                        if not itemOfInteractable(d, crate) then
                            fireInteractable(d)
                        end
                    end
                end
            end
        end
    end
end

local knownTools = nil

local function collectTools()
    local set = {}
    local bp  = lp:FindFirstChild("Backpack")
    if bp then
        for _, t in ipairs(bp:GetChildren()) do
            if t:IsA("Tool") then set[t] = true end
        end
    end
    local ch = lp.Character
    if ch then
        for _, t in ipairs(ch:GetChildren()) do
            if t:IsA("Tool") then set[t] = true end
        end
    end
    return set
end

local function onToolGained(t)
    if not itemFor(t.Name) then return end
    local ch   = lp.Character
    local chrp = ch and ch:FindFirstChild("HumanoidRootPart")
    if not chrp then return end
    for crate in pairs(supplyKind.items) do
        local part = primaryPart(crate)
        if part and (part.Position - chrp.Position).Magnitude <= cfg.supply.lootRadius then
            print("[VANTA] Item pego perto da caixa (" .. t.Name .. "): caixa removida do ESP")
            markLooted(crate)
            sniperReturn()
        end
    end
end

local function pollTools()
    local now = collectTools()
    if knownTools then
        for t in pairs(now) do
            if not knownTools[t] then onToolGained(t) end
        end
    end
    knownTools = now
end

-- AUTO SCRAP (anda até cada scrap — sem teleporte)
local farmSkip   = setmetatable({}, { __mode = "k" })
local farmOrigin = nil   -- Vector3
local farmWarnAt = 0

local function farmReturn()
    if not farmOrigin then return end
    local o = farmOrigin
    farmOrigin = nil
    walkTo("farm", o, 4, 45, nil, nil)
end

local function touchScrap(inst, part, chrp)
    for _, d in ipairs(inst:GetDescendants()) do
        if d:IsA("ProximityPrompt") or d:IsA("ClickDetector") then
            fireInteractable(d)
        end
    end
    -- toque forçado só quando já está em cima do scrap
    if fireTouch and (part.Position - chrp.Position).Magnitude <= 8 then
        pcall(function()
            fireTouch(chrp, part, 0)
            fireTouch(chrp, part, 1)
        end)
    end
end

local function farmStep()
    local ch   = lp.Character
    local chrp = ch and ch:FindFirstChild("HumanoidRootPart")
    local hum  = ch and ch:FindFirstChildOfClass("Humanoid")
    if not chrp or not hum or hum.Health <= 0 then return end
    if sniperOrigin or sniperTrip then return end

    local _, rhrp = getRake()
    if rhrp and (rhrp.Position - chrp.Position).Magnitude < cfg.farm.pauseNearRake then
        farmReturn()
        return
    end

    local now  = os.clock()
    local list = {}
    for inst in pairs(senseKind.items) do
        list[#list + 1] = inst
    end

    local best, bestPart, bestD
    for _, inst in ipairs(list) do
        if inst.Parent and (farmSkip[inst] or 0) < now then
            local part = primaryPart(inst)
            if part then
                local safe = true
                if rhrp and (part.Position - rhrp.Position).Magnitude < cfg.farm.rakeSafe then
                    safe = false
                end
                if safe then
                    local d = (part.Position - chrp.Position).Magnitude
                    if not bestD or d < bestD then
                        best, bestPart, bestD = inst, part, d
                    end
                end
            end
        end
    end

    if not best then
        if cfg.farm.returnWhenDone then
            farmReturn()
        else
            farmOrigin = nil
        end
        if #list == 0 and now - farmWarnAt > 15 then
            farmWarnAt = now
            print("[VANTA] Auto Scrap: nenhum scrap detectado (procuro nomes com 'scrap').")
        end
        return
    end

    if not farmOrigin then farmOrigin = chrp.Position end

    local _, busy = walkTo("farm", bestPart.Position, 3, 20,
        function() return not (cfg.farm.enabled and best.Parent) end,
        cfg.farm.pauseNearRake)
    if busy then return end   -- sniper está andando: tenta de novo daqui a pouco

    local ch2   = lp.Character
    local chrp2 = ch2 and ch2:FindFirstChild("HumanoidRootPart")
    local close = false
    if chrp2 and best.Parent and bestPart.Parent then
        close = (bestPart.Position - chrp2.Position).Magnitude <= 8
        if close then
            touchScrap(best, bestPart, chrp2)
            local t0 = os.clock()
            while alive and cfg.farm.enabled and best.Parent and os.clock() - t0 < cfg.farm.dwell do
                task.wait(0.05)
            end
        end
    end
    if best.Parent then
        farmSkip[best] = os.clock() + (close and cfg.farm.skipFor or 20)
    end
end

-- UNLOAD
unload = function()
    if not alive then return end
    alive = false   -- walkTo e as threads param sozinhos

    if uvHeld then uvRelease(getEquippedTool()) end
    if heldVia then mouseButton(false) end

    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    table.clear(conns)

    for _, c in pairs(trackerLabels) do pcall(function() c:Disconnect() end) end
    table.clear(trackerLabels)

    for _, K in ipairs(kinds) do K.clear() end
    pcall(function() espFolder:Destroy() end)
    if sg then pcall(function() sg:Destroy() end) end

    if env.VANTA_UNLOAD == unload then env.VANTA_UNLOAD = nil end
end

-- GUI
do
    local e = pg:FindFirstChild("VantaGui")
    if e then e:Destroy() end
end

sg = Instance.new("ScreenGui")
sg.Name           = "VantaGui"
sg.ResetOnSpawn   = false
sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
sg.Parent         = pg

local WIN_W, WIN_H = 270, 326

win = Instance.new("Frame")
win.Name             = "Window"
win.Size             = UDim2.new(0, WIN_W, 0, WIN_H)
win.Position         = UDim2.new(0.5, -WIN_W / 2, 0.02, 0)
win.BackgroundColor3 = Color3.fromRGB(8, 8, 12)
win.BorderSizePixel  = 0
win.Active           = true
win.Parent           = sg
Instance.new("UICorner", win).CornerRadius = UDim.new(0, 12)

local wStroke = Instance.new("UIStroke", win)
wStroke.Color     = Color3.fromRGB(90, 55, 180)
wStroke.Thickness = 1.4

local function setWindowVisible(v)
    win.Visible = v
end

local top = Instance.new("Frame", win)
top.Size             = UDim2.new(1, 0, 0, 34)
top.BackgroundColor3 = Color3.fromRGB(16, 10, 32)
top.BorderSizePixel  = 0
Instance.new("UICorner", top).CornerRadius = UDim.new(0, 12)

local topPatch = Instance.new("Frame", top)
topPatch.Size             = UDim2.new(1, 0, 0.5, 0)
topPatch.Position         = UDim2.new(0, 0, 0.5, 0)
topPatch.BackgroundColor3 = Color3.fromRGB(16, 10, 32)
topPatch.BorderSizePixel  = 0

local dot = Instance.new("Frame", top)
dot.Size             = UDim2.new(0, 8, 0, 8)
dot.Position         = UDim2.new(0, 12, 0.5, -4)
dot.BackgroundColor3 = Color3.fromRGB(120, 70, 220)
dot.BorderSizePixel  = 0
Instance.new("UICorner", dot).CornerRadius = UDim.new(1, 0)

local titleLbl = Instance.new("TextLabel", top)
titleLbl.Size                   = UDim2.new(1, -112, 1, 0)
titleLbl.Position               = UDim2.new(0, 28, 0, 0)
titleLbl.BackgroundTransparency = 1
titleLbl.Text                   = "VANTA  ·  Rake Suite"
titleLbl.TextColor3             = Color3.fromRGB(190, 160, 255)
titleLbl.Font                   = Enum.Font.GothamBold
titleLbl.TextSize               = 13
titleLbl.TextXAlignment         = Enum.TextXAlignment.Left

local function topButton(text, xOff, bg, fg)
    local b = Instance.new("TextButton", top)
    b.Size             = UDim2.new(0, 28, 0, 24)
    b.Position         = UDim2.new(1, xOff, 0.5, -12)
    b.BackgroundColor3 = bg
    b.BorderSizePixel  = 0
    b.Text             = text
    b.TextColor3       = fg
    b.Font             = Enum.Font.GothamBold
    b.TextSize         = 13
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 7)
    return b
end

local hideBtn  = topButton("-", -68, Color3.fromRGB(34, 28, 60), Color3.fromRGB(190, 160, 255))
local closeBtn = topButton("X", -36, Color3.fromRGB(60, 25, 40), Color3.fromRGB(255, 130, 150))
bind(hideBtn.Activated,  function() setWindowVisible(false) end)
bind(closeBtn.Activated, function() unload() end)

local bubble = Instance.new("TextButton", sg)
bubble.Name             = "VantaBubble"
bubble.Size             = UDim2.new(0, 38, 0, 38)
bubble.Position         = UDim2.new(0, 12, 0.45, 0)
bubble.BackgroundColor3 = Color3.fromRGB(70, 40, 150)
bubble.BorderSizePixel  = 0
bubble.Text             = "V"
bubble.TextColor3       = Color3.fromRGB(235, 225, 255)
bubble.Font             = Enum.Font.GothamBold
bubble.TextSize         = 16
bubble.AutoButtonColor  = true
bubble.ZIndex           = 5
Instance.new("UICorner", bubble).CornerRadius = UDim.new(1, 0)
local bStroke = Instance.new("UIStroke", bubble)
bStroke.Color     = Color3.fromRGB(150, 110, 255)
bStroke.Thickness = 1.2

local bDrag, bInput, bStart, bPos, bMoved = false, nil, nil, nil, 0

bind(bubble.InputBegan, function(inp)
    if inp.UserInputType == Enum.UserInputType.MouseButton1
    or inp.UserInputType == Enum.UserInputType.Touch then
        bDrag  = true
        bStart = inp.Position
        bPos   = bubble.Position
        bMoved = 0
        local c
        c = inp.Changed:Connect(function()
            if inp.UserInputState == Enum.UserInputState.End then
                bDrag = false
                c:Disconnect()
                if bMoved < 8 then
                    setWindowVisible(not win.Visible)
                end
            end
        end)
    end
end)

bind(bubble.InputChanged, function(inp)
    if inp.UserInputType == Enum.UserInputType.MouseMovement
    or inp.UserInputType == Enum.UserInputType.Touch then
        bInput = inp
    end
end)

bind(UserInputService.InputChanged, function(inp)
    if bDrag and inp == bInput then
        local delta = inp.Position - bStart
        bMoved = math.max(bMoved, math.sqrt(delta.X * delta.X + delta.Y * delta.Y))
        bubble.Position = UDim2.new(
            bPos.X.Scale, bPos.X.Offset + delta.X,
            bPos.Y.Scale, bPos.Y.Offset + delta.Y
        )
    end
end)

local pageNames = { "Combate", "ESP", "Supply", "Pontos" }
local pages, tabBtns = {}, {}

local function showPage(name)
    for n, f in pairs(pages) do f.Visible = (n == name) end
    for n, b in pairs(tabBtns) do
        local on = (n == name)
        b.BackgroundColor3 = on and Color3.fromRGB(95, 55, 195) or Color3.fromRGB(22, 20, 34)
        b.TextColor3       = on and Color3.fromRGB(235, 225, 255) or Color3.fromRGB(150, 140, 185)
    end
end

for i, n in ipairs(pageNames) do
    local b = Instance.new("TextButton", win)
    b.Size             = UDim2.new(0, 58, 0, 26)
    b.Position         = UDim2.new(0, 10 + (i - 1) * 64, 0, 38)
    b.BorderSizePixel  = 0
    b.Text             = n
    b.Font             = Enum.Font.GothamBold
    b.TextSize         = 11
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 8)
    tabBtns[n] = b

    local f = Instance.new("Frame", win)
    f.Size                   = UDim2.new(0, WIN_W - 20, 0, 200)
    f.Position               = UDim2.new(0, 10, 0, 70)
    f.BackgroundTransparency = 1
    f.Visible                = false
    pages[n] = f

    bind(b.Activated, function() showPage(n) end)
end

local function makeToggle(parent, label, yPos, getter, setter)
    local row = Instance.new("Frame", parent)
    row.Size             = UDim2.new(1, 0, 0, 36)
    row.Position         = UDim2.new(0, 0, 0, yPos)
    row.BackgroundColor3 = Color3.fromRGB(16, 14, 26)
    row.BorderSizePixel  = 0
    Instance.new("UICorner", row).CornerRadius = UDim.new(0, 9)

    local lbl = Instance.new("TextLabel", row)
    lbl.Size                   = UDim2.new(1, -65, 1, 0)
    lbl.Position               = UDim2.new(0, 12, 0, 0)
    lbl.BackgroundTransparency = 1
    lbl.Text                   = label
    lbl.TextColor3             = Color3.fromRGB(215, 210, 235)
    lbl.Font                   = Enum.Font.Gotham
    lbl.TextSize               = 12
    lbl.TextXAlignment         = Enum.TextXAlignment.Left

    local pill = Instance.new("Frame", row)
    pill.Size             = UDim2.new(0, 46, 0, 24)
    pill.Position         = UDim2.new(1, -58, 0.5, -12)
    pill.BackgroundColor3 = Color3.fromRGB(40, 36, 58)
    pill.BorderSizePixel  = 0
    Instance.new("UICorner", pill).CornerRadius = UDim.new(1, 0)

    local knob = Instance.new("Frame", pill)
    knob.Size             = UDim2.new(0, 20, 0, 20)
    knob.Position         = UDim2.new(0, 2, 0.5, -10)
    knob.BackgroundColor3 = Color3.fromRGB(110, 100, 145)
    knob.BorderSizePixel  = 0
    Instance.new("UICorner", knob).CornerRadius = UDim.new(1, 0)

    local function refresh()
        local on = getter()
        TweenService:Create(pill, TweenInfo.new(0.18, Enum.EasingStyle.Quad), {
            BackgroundColor3 = on and Color3.fromRGB(95, 55, 195) or Color3.fromRGB(40, 36, 58),
        }):Play()
        TweenService:Create(knob, TweenInfo.new(0.18, Enum.EasingStyle.Quad), {
            Position         = on and UDim2.new(1, -22, 0.5, -10) or UDim2.new(0, 2, 0.5, -10),
            BackgroundColor3 = on and Color3.fromRGB(230, 210, 255) or Color3.fromRGB(110, 100, 145),
        }):Play()
    end

    bind(pill.InputBegan, function(inp)
        if inp.UserInputType == Enum.UserInputType.MouseButton1
        or inp.UserInputType == Enum.UserInputType.Touch then
            setter(not getter())
            refresh()
        end
    end)

    refresh()
    return refresh
end

local function makeLabel(parent, text, yPos, h)
    local l = Instance.new("TextLabel", parent)
    l.Size                   = UDim2.new(1, 0, 0, h)
    l.Position               = UDim2.new(0, 0, 0, yPos)
    l.BackgroundTransparency = 1
    l.Text                   = text
    l.TextColor3             = Color3.fromRGB(130, 120, 165)
    l.Font                   = Enum.Font.Gotham
    l.TextSize               = 11
    l.TextWrapped            = true
    l.TextXAlignment         = Enum.TextXAlignment.Left
    l.TextYAlignment         = Enum.TextYAlignment.Top
    return l
end

local function makeChip(parent, text, x, y, w, getter, setter)
    local b = Instance.new("TextButton", parent)
    b.Size            = UDim2.new(0, w, 0, 24)
    b.Position        = UDim2.new(0, x, 0, y)
    b.BorderSizePixel = 0
    b.Text            = text
    b.Font            = Enum.Font.Gotham
    b.TextSize        = 11
    b.AutoButtonColor = false
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 7)

    local function refresh()
        local on = getter()
        b.BackgroundColor3 = on and Color3.fromRGB(95, 55, 195) or Color3.fromRGB(26, 22, 40)
        b.TextColor3       = on and Color3.fromRGB(235, 225, 255) or Color3.fromRGB(140, 130, 175)
    end

    bind(b.Activated, function()
        setter(not getter())
        refresh()
    end)
    refresh()
end

makeToggle(pages["Combate"], "StunStick Triggerbot", 0,
    function() return cfg.stick.enabled end,
    function(v) cfg.stick.enabled = v end)

makeToggle(pages["Combate"], "UV Triggerbot", 40,
    function() return cfg.uv.enabled end,
    function(v) cfg.uv.enabled = v end)

makeLabel(pages["Combate"], "Stick: você mira, ele bate (sem mira automática). UV: liga e mira sozinha ao segurar. Mexer na câmera ou fugir solta a mira.", 86, 44)

makeChip(pages["Combate"], "Clique por toque (mobile)", 0, 136, 190,
    function() return cfg.input.touch end,
    function(v) cfg.input.touch = v end)

makeToggle(pages["ESP"], "Tracker (studs reais)", 0,
    function() return cfg.tracker.enabled end,
    function(v) cfg.tracker.enabled = v end)

makeToggle(pages["ESP"], "Flare Gun ESP", 40,
    function() return cfg.flare.enabled end,
    function(v)
        cfg.flare.enabled = v
        syncKind(flareKind)
    end)

makeToggle(pages["ESP"], "Sentidos (scraps brilham)", 80,
    function() return cfg.sense.enabled end,
    function(v)
        cfg.sense.enabled = v
        syncKind(senseKind)
    end)

makeToggle(pages["ESP"], "ESP caixa de suprimentos", 120,
    function() return cfg.supply.esp end,
    function(v)
        cfg.supply.esp = v
        syncKind(supplyKind)
    end)

makeToggle(pages["Supply"], "Abrir caixa instantâneo", 0,
    function() return cfg.open.enabled end,
    function(v)
        cfg.open.enabled = v
        syncKind(supplyKind)
    end)

makeToggle(pages["Supply"], "Supply Sniper", 40,
    function() return cfg.sniper.enabled end,
    function(v)
        cfg.sniper.enabled = v
        syncKind(supplyKind)
    end)

makeToggle(pages["Supply"], "Andar até a caixa (sniper)", 80,
    function() return cfg.sniper.walk end,
    function(v) cfg.sniper.walk = v end)

makeLabel(pages["Supply"], "Itens do sniper (prioridade: esquerda -> direita, linha 1 depois 2)", 120, 16)

for i, it in ipairs(ITEMS) do
    local col = (i - 1) % 3
    local row = math.floor((i - 1) / 3)
    makeChip(pages["Supply"], it.label, col * 86, 140 + row * 28, 78,
        function() return cfg.sniper.items[it.id] end,
        function(v) cfg.sniper.items[it.id] = v end)
end

makeToggle(pages["Pontos"], "Auto Scrap (coletar)", 0,
    function() return cfg.farm.enabled end,
    function(v)
        cfg.farm.enabled = v
        syncKind(senseKind)
    end)

makeToggle(pages["Pontos"], "Voltar ao ponto inicial", 40,
    function() return cfg.farm.returnWhenDone end,
    function(v) cfg.farm.returnWhenDone = v end)

makeLabel(pages["Pontos"], "Anda até cada scrap (sem teleporte), pega e volta andando. Não vai atrás de scrap perto do Rake e para se ele chegar perto. Se você mexer no analógico, ele solta o controle. Venda no Shop (Sell) pra virar pontos.", 86, 80)

showPage("Combate")

local statusBg = Instance.new("Frame", win)
statusBg.Size             = UDim2.new(1, -20, 0, 44)
statusBg.Position         = UDim2.new(0, 10, 0, 274)
statusBg.BackgroundColor3 = Color3.fromRGB(12, 10, 20)
statusBg.BorderSizePixel  = 0
Instance.new("UICorner", statusBg).CornerRadius = UDim.new(0, 8)

local statusLbl = Instance.new("TextLabel", statusBg)
statusLbl.Size                   = UDim2.new(1, 0, 0.5, 0)
statusLbl.BackgroundTransparency = 1
statusLbl.Text                   = "Rake: não encontrado"
statusLbl.TextColor3             = Color3.fromRGB(100, 90, 130)
statusLbl.Font                   = Enum.Font.Gotham
statusLbl.TextSize               = 11

local toolLbl = Instance.new("TextLabel", statusBg)
toolLbl.Size                   = UDim2.new(1, 0, 0.5, 0)
toolLbl.Position               = UDim2.new(0, 0, 0.5, 0)
toolLbl.BackgroundTransparency = 1
toolLbl.Text                   = "Item: nenhum"
toolLbl.TextColor3             = Color3.fromRGB(150, 140, 185)
toolLbl.Font                   = Enum.Font.Gotham
toolLbl.TextSize               = 10
toolLbl.TextTruncate           = Enum.TextTruncate.AtEnd

local dragging, dragInput, dragStart, startPos

bind(top.InputBegan, function(inp)
    if inp.UserInputType == Enum.UserInputType.MouseButton1
    or inp.UserInputType == Enum.UserInputType.Touch then
        dragging  = true
        dragStart = inp.Position
        startPos  = win.Position
        local c
        c = inp.Changed:Connect(function()
            if inp.UserInputState == Enum.UserInputState.End then
                dragging = false
                c:Disconnect()
            end
        end)
    end
end)

bind(top.InputChanged, function(inp)
    if inp.UserInputType == Enum.UserInputType.MouseMovement
    or inp.UserInputType == Enum.UserInputType.Touch then
        dragInput = inp
    end
end)

bind(UserInputService.InputChanged, function(inp)
    if dragging and inp == dragInput then
        local delta = inp.Position - dragStart
        win.Position = UDim2.new(
            startPos.X.Scale, startPos.X.Offset + delta.X,
            startPos.Y.Scale, startPos.Y.Offset + delta.Y
        )
    end
end)

bind(UserInputService.InputBegan, function(inp, gp)
    if gp then return end
    if inp.KeyCode == Enum.KeyCode.RightShift then
        setWindowVisible(not win.Visible)
    elseif inp.KeyCode == Enum.KeyCode.Delete then
        unload()
    end
end)

-- LOOPS

-- busca do Rake em thread própria: rápida nos filhos diretos do workspace (0,5s)
-- e varredura completa em pedaços (a cada 5s) — nunca bloqueia o Heartbeat
task.spawn(function()
    local lastDeep = 0
    while alive do
        if not (rakeModel and rakeValid(rakeModel)) then
            rakeModel = nil
            local found
            for _, v in ipairs(workspace:GetChildren()) do
                if isRakeModel(v) then
                    found = v
                    break
                end
            end
            if not found and os.clock() - lastDeep >= 5 then
                lastDeep = os.clock()
                local n = 0
                for _, v in ipairs(workspace:GetDescendants()) do
                    if not alive then return end
                    n += 1
                    if n % 2500 == 0 then task.wait() end
                    if isRakeModel(v) then
                        found = v
                        break
                    end
                end
            end
            rakeModel = found
        end
        task.wait(0.5)
    end
end)

task.spawn(function()
    while alive do
        local _, rhrp = getRake()
        local char    = lp.Character
        local chrp    = char and char:FindFirstChild("HumanoidRootPart")
        local hum     = char and char:FindFirstChildOfClass("Humanoid")
        if rhrp and chrp then
            local d   = (rhrp.Position - chrp.Position).Magnitude
            local col = d < 12 and Color3.fromRGB(255, 70, 70)
                     or d < 35 and Color3.fromRGB(255, 170, 50)
                     or Color3.fromRGB(80, 215, 120)
            statusLbl.TextColor3 = col
            statusLbl.Text       = string.format("Rake: %.1f studs", d)
        else
            statusLbl.TextColor3 = Color3.fromRGB(100, 90, 130)
            statusLbl.Text       = "Rake: não encontrado"
        end

        -- linha de diagnóstico: item -> papel | modo de clique | WalkSpeed atual
        local tool = getEquippedTool()
        local inpMode = cfg.input.touch and "toque" or "mouse"
        local ws      = hum and math.floor(hum.WalkSpeed + 0.5) or 0
        local slow    = next(wsWarned) and " | JOGO LENTO" or ""
        if tool then
            local role = matchesAny(tool.Name, STICK_NAMES) and "STICK"
                      or matchesAny(tool.Name, UV_NAMES)    and "UV"
                      or "ignorado"
            toolLbl.Text = tool.Name .. " -> " .. role .. " | " .. inpMode .. " | WS " .. ws .. slow
        else
            toolLbl.Text = "sem item | " .. inpMode .. " | WS " .. ws .. slow
        end
        task.wait(0.4)
    end
end)

task.spawn(function()
    local since, warned = nil, false
    while alive do
        if cfg.tracker.enabled then
            since = since or os.clock()
            pcall(scanTracker)
            if not warned and trackerCount() == 0 and os.clock() - since > 10 then
                warned = true
                print("[VANTA] Tracker: nenhum texto com 'signal' ou 'studs' encontrado. Equipa o Tracker e confere o console.")
            end
        else
            since, warned = nil, false
        end
        task.wait(1)
    end
end)

task.spawn(function()
    while alive do
        pcall(tickKinds)
        task.wait(0.2)
    end
end)

task.spawn(function()
    while alive do
        if cfg.open.enabled or cfg.sniper.enabled then
            pcall(supplyStep)
        end
        task.wait(0.12)
    end
end)

task.spawn(function()
    while alive do
        if supplyKind.def.enabled() then
            pcall(pollTools)
        else
            knownTools = nil
        end
        task.wait(0.25)
    end
end)

task.spawn(function()
    while alive do
        if cfg.farm.enabled then
            pcall(farmStep)
            task.wait(0.05)
        else
            if farmOrigin then pcall(farmReturn) end
            task.wait(0.3)
        end
    end
end)

env.VANTA_UNLOAD = unload
print("[VANTA] Suite carregada. Bolha V / RightShift = abrir/fechar. X ou Delete = descarregar tudo.")
-- FIM DO SCRIPT
