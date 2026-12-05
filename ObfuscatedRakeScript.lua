-- ╔══════════════════════════════════════════════════════╗
-- ║         VANTA SUITE — The Rake Remastered            ║
-- ║  Combate · Lootbox · Scrap · Extra · Trap · ESP · Log ║
-- ╚══════════════════════════════════════════════════════╝
--
-- ESTRUTURA: o Lua/Luau aceita no máx. 200 variáveis `local` ativas por função/arquivo.
-- Cada módulo fica dentro de um bloco `do ... end` e só exporta o que os outros usam.
-- Se for mexer: não crie `local` solto no topo, coloque dentro do bloco.
--
-- ERROS: tudo que roda em loop passa por safe(): se der erro, ele aparece na aba Log
-- (antes ficava mudo e o módulo "não funcionava" sem dizer por quê).

local Players                = game:GetService("Players")
local RunService             = game:GetService("RunService")
local UserInputService       = game:GetService("UserInputService")
local TweenService           = game:GetService("TweenService")
local ProximityPromptService = game:GetService("ProximityPromptService")
local PathfindingService     = game:GetService("PathfindingService")
local ReplicatedStorage      = game:GetService("ReplicatedStorage")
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

-- o jogo pode trocar a câmera (respawn): mantém a referência certa
bind(workspace:GetPropertyChangedSignal("CurrentCamera"), function()
    camera = workspace.CurrentCamera
end)

-- log: vai pro console E pra aba "Log" da janela (dá pra tirar print no celular)
local logLines = {}
local function log(msg)
    print("[VANTA] " .. msg)
    logLines[#logLines + 1] = os.date("%H:%M:%S") .. " " .. msg
    if #logLines > 40 then table.remove(logLines, 1) end
end

-- roda fn(...) protegido; erro novo vai pro Log (1x por mensagem)
local errSeen = {}
local function safe(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        local key = tostring(err):sub(1, 140)
        if not errSeen[key] then
            errSeen[key] = true
            log("ERRO: " .. key)
        end
    end
    return ok
end

-- aviso que só aparece 1x (ex.: "seu executor não tem X")
local warned = {}
local function warnOnce(key, msg)
    if not warned[key] then
        warned[key] = true
        log(msg)
    end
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
        touch = UserInputService.TouchEnabled,   -- celular: toque. PC: mouse. (botão na aba Combate troca)
    },
    yield = {                  -- o script larga a câmera/personagem quando VOCÊ assume
        camera = 0.35,         -- s sem mirar depois de você arrastar a câmera
        flee   = true,         -- se você anda pra longe do Rake, solta a mira
    },
    tp = {                     -- "teleporte" SEM pulo: desliza em velocidade limitada (anti-cheat de
        speed  = 55,           -- teleporte olha deslocamento por tempo). studs/s — suba/desça se precisar
        noclip = true,         -- atravessa paredes só durante o deslize
    },
    afk = {
        enabled     = false,   -- sobe e fica parado no alto, onde o Rake não alcança
        height      = 250,     -- studs acima de onde você está
        speed       = 60,      -- studs/s da subida/descida
        auto        = false,   -- AUTOMÁTICO: sobe sozinho com vida baixa + Rake perto
        hpBelow     = 0.5,     -- fração da vida abaixo da qual o automático sobe
        rakeWithin  = 18,      -- studs: Rake mais perto que isso dispara o automático
        backWhenFar = 120,     -- studs (na horizontal): Rake mais longe que isso (e vida >= 80%) -> desce
    },
    stick = {                  -- TRIGGERBOT: você mira, ele bate. Não trava a câmera.
        enabled      = true,   -- liga sozinho ao segurar o stick
        strict       = true,   -- modo estrito (anti hit no ar): alcance real + linha de visão + mesma altura
        strictMargin = 1.2,    -- studs: distância AGORA pode passar do alcance só até isso
        maxDy        = 4,      -- studs: diferença de altura máxima (outro andar não acerta)
        losCheck     = true,   -- parede entre vocês -> não bate (ignora partes sem colisão)
        missStreak   = 2,      -- erros seguidos -> pausa + alcance menor + sem pré-golpe por 6s
        missPause    = 1.5,    -- s de pausa depois da sequência de erros
        preswing     = true,   -- técnica de high ping: bate ANTES do Rake chegar (ver strikeDistance)
        reach        = 7,      -- studs: alcance do golpe (aprende sozinho entre reachMin e reachMax)
        reachMin     = 5.5,
        reachMax     = 9,
        learn        = true,   -- ajusta o alcance conforme acerta/erra (ver stickResult)
        approach     = 2.5,    -- studs: o pré-golpe só vale se agora ele já está a até reach+approach
        faceOnSwing  = true,   -- vira o corpo (só o giro) pro Rake na hora do golpe
        faceFor      = 0.25,   -- s que o corpo fica virado (cobre ping + animação)
        hitRadius    = 3.0,    -- studs: "tamanho" do Rake pra decidir se você está mirando nele
        minCone      = 6,      -- graus: tolerância mínima da sua mira (de longe)
        maxCone      = 25,     -- graus: tolerância máxima (de perto)
        pingScale    = 1.0,    -- multiplicador do ping na previsão (1.0 = ping inteiro)
        windup       = 0.10,   -- s entre o clique e o frame do golpe que machuca
        extraLead    = 0.02,   -- s de folga extra
        maxLead      = 0.3,    -- s: teto da antecipação
        minDelay     = 0.0,    -- delay antes do swing (0 = o mais cedo possível)
        maxDelay     = 0.02,
        cooldown     = 0.6,    -- tempo entre swings
    },
    uv = {
        enabled      = true,   -- liga sozinha ao segurar a UV perto do Rake
        method       = "auto", -- "auto" testa toque > segurar > evento > Activate até a luz ligar; ou fixe um
        actEvery     = 0.45,   -- s entre tentativas de ligar
        tryPerMethod = 2,      -- tentativas por método antes de trocar (no auto)
        range        = 20,     -- studs — só liga dentro desse raio (previsto com o ping)
        face         = true,   -- gira o personagem pro Rake (só parado)
        useHead      = true,   -- mira na CABEÇA (mais dano), um pouco acima dela
        headLift     = 0.5,    -- studs acima da Head
        aimOffset    = 2.2,    -- studs acima do HRP se o Rake não tiver Head
        lead         = 0.06,
        smooth       = 14,     -- velocidade da câmera (1/s)
    },
    stamina = {
        enabled = false,       -- stamina infinita (acha o valor/atributo/tabela da stamina)
        useGc   = true,        -- último recurso: varre a memória (getgc), 1x por vida
    },
    fall = {
        enabled     = true,    -- pouso suave: corta a velocidade de queda um instante antes do chão
        minSpeed    = 35,      -- studs/s: só age em queda mais rápida que isso
        landSpeed   = 16,      -- studs/s: velocidade de pouso
        lookAhead   = 0.14,    -- s de antecedência na checagem do chão
        blockRemote = false,   -- opcional: bloqueia remotes com "fall" no nome (precisa de hookmetamethod)
    },
    trap = {
        auto      = false,     -- joga trap no Rake sozinho quando ele chega perto
        range     = 30,        -- studs: distância do Rake pra o auto-trap
        cooldown  = 5,         -- s entre traps no auto
        nameMatch = { "trap" },-- nome do item de trap
    },
    tracker = {
        enabled   = false,     -- troca "Lost signal" pela distância real
    },
    flare = {
        enabled   = false,     -- ESP da flare gun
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
        -- nomes da lootbox (o botão "Aprender nome" na aba Supply acrescenta o certo sozinho)
        strong      = { "supply", "airdrop", "lootbox", "loot box" },
        weak        = { "crate" },
        -- nomes que NUNCA são a lootbox (marcadores, spawns, lojas, cenário da caverna)
        exclude     = { "spawn", "point", "marker", "zone", "region", "trigger", "shop", "vendor", "store", "merchant", "stock", "cave" },
        color       = Color3.fromRGB(80, 200, 255),
        lootRadius  = 30,      -- pegou item a até X studs da caixa -> caixa sai do ESP
        landedAfter = 0.4,     -- s parada = caixa pousou
        guiRadius   = 45,      -- só procura tela de escolha perto da caixa
    },
    open = {
        enabled = false,       -- lootbox abre instantâneo (HoldDuration 0) assim que você está no alcance
        range   = 16,
        reach   = 0,           -- >0 estica o alcance do prompt (o servidor costuma recusar de longe)
    },
    sniper = {                 -- pega o item que você quer NO INSTANTE em que ele aparece
        enabled     = false,
        mode        = "stay",  -- "stay" só reage (sem mover você) | "glide" desliza até a lootbox | "walk" anda
        groundRange = 40,      -- studs: item que cai no chão só é pego se estiver até aqui
        rakeSafe    = 40,      -- studs: glide/walk não vão se o Rake estiver mais perto da lootbox que isso
        maxTime     = 10,      -- s tentando uma mesma lootbox
        returnAfter = 6,       -- s depois de chegar: volta ao ponto de origem (glide/walk)
        items       = { uv = true, stick = true, vest = false, tracker = false, aid = false, vit = false },
    },
    farm = {                   -- coleta scraps (scrap -> pontos no Shop)
        enabled        = false,
        mode           = "pull", -- "pull" toca de onde você está (não move nada) | "glide" desliza até cada um | "walk" anda
        includeFlare   = true,   -- inclui a flare gun
        batch          = 2,      -- pull: quantos por rodada (0,5s)
        dwell          = 0.35,   -- glide/walk: s parado em cima de cada scrap
        rakeSafe       = 45,     -- studs: não vai atrás de scrap perto do Rake
        pauseNearRake  = 60,     -- studs: se o Rake chegar nisso, para e volta
        skipFor        = 90,     -- s: ignora scrap que não deu pra coletar
        returnWhenDone = true,   -- volta ao ponto inicial quando acabar (glide/walk)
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

local function itemFor(text)
    local low = text:lower()
    for _, it in ipairs(ITEMS) do
        for _, kw in ipairs(it.kw) do
            local hit
            if kw == "uv" then   -- "uv" só como palavra (evita falso positivo dentro de outras)
                hit = (" " .. low .. " "):find("[^%a]uv[^%a]") ~= nil
            else
                hit = low:find(kw, 1, true) ~= nil
            end
            if hit then return it.id end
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
local getPing
do
    local pingMs, pingAt = 80, 0
    function getPing()
        local now = os.clock()
        if now - pingAt > 1 then
            pingAt = now
            pcall(function()
                pingMs = StatsService.Network.ServerStatsItem["Data Ping"]:GetValue()
            end)
        end
        return pingMs
    end
end

-- velocidade do Rake estimada pelo que a gente VÊ (suavizada). Funciona mesmo se o
-- servidor move o Rake por CFrame/tween (AssemblyLinearVelocity zerada).
local rkVel = Vector3.zero          -- exportado: o Heartbeat zera quando o Rake some
local rkReset, updateRakeVel, rakeVelocity
do
    local rkPos = nil
    function rkReset()
        rkPos, rkVel = nil, Vector3.zero
    end
    function updateRakeVel(rakeHRP, dt)
        local p = rakeHRP.Position
        if rkPos and dt > 0 and dt < 0.2 then
            local v = (p - rkPos) / dt
            if v.Magnitude < 120 then rkVel = rkVel:Lerp(v, 0.35) end
        end
        rkPos = p
    end
    function rakeVelocity(hrp)
        if rkVel.Magnitude > 0.5 then return rkVel end
        local ok, v = pcall(function() return hrp.AssemblyLinearVelocity end)
        return (ok and v) or Vector3.zero
    end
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
    return base + rakeVelocity(hrp) * (c.lead + getPing() / 2000)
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
-- MOVIMENTO (andar / deslizar até algo)
-- walkTo: PathfindingService + Humanoid:MoveTo, na velocidade normal.
-- glideTo: "teleporte" sem pulo — move o personagem em velocidade LIMITADA (cfg.tp.speed),
--   frame a frame, em linha reta (com noclip só durante o deslize). Teleporte instantâneo
--   é o que o anti-cheat pega (deslocamento enorme em um tick); aqui o deslocamento por
--   segundo fica baixo. Não sei o limite do anti-cheat desse jogo: se ainda der flag,
--   baixe cfg.tp.speed.
-- Os dois param se o Rake chegar perto, se você mexer no analógico ou se travar.
-- Uma coisa se movendo por vez (moveOwner).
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

-- retorna: chegou?, ocupado?
local function glideTo(owner, target, speed, abortFn, rakeSafe)
    if moveOwner and moveOwner ~= owner then return false, true end

    local ch  = lp.Character
    local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
    local hum = ch and ch:FindFirstChildOfClass("Humanoid")
    if not hrp or not hum or hum.Health <= 0 then return false, false end

    moveOwner = owner

    local restore = {}
    if cfg.tp.noclip then
        for _, p in ipairs(ch:GetDescendants()) do
            if p:IsA("BasePart") and p.CanCollide then
                restore[#restore + 1] = p
                p.CanCollide = false
            end
        end
    end

    local function finish(ok)
        for _, p in ipairs(restore) do
            if p.Parent then p.CanCollide = true end
        end
        pcall(function() hrp.AssemblyLinearVelocity = Vector3.zero end)
        moveOwner = nil
        return ok, false
    end

    local t0, overrideSince = os.clock(), nil
    while true do
        if not alive or hum.Health <= 0 or not hrp.Parent then return finish(false) end
        if abortFn and abortFn() then return finish(false) end
        if os.clock() - t0 > 90 then return finish(false) end
        if rakeSafe then
            local _, rh = getRake()
            if rh and (rh.Position - hrp.Position).Magnitude < rakeSafe then return finish(false) end
        end

        local pos  = hrp.Position
        local to   = target - pos
        local dist = to.Magnitude
        if dist <= 1.5 then return finish(true) end

        -- você mexeu no analógico: solta o controle
        if hum.MoveDirection.Magnitude > 0.1 then
            overrideSince = overrideSince or os.clock()
            if os.clock() - overrideSince > 0.4 then return finish(false) end
        else
            overrideSince = nil
        end

        local dt   = RunService.Heartbeat:Wait()
        local step = math.min(speed * dt, dist)
        local rot  = hrp.CFrame - hrp.CFrame.Position
        hrp.CFrame = CFrame.new(pos + to.Unit * step) * rot
        hrp.AssemblyLinearVelocity = Vector3.zero
    end
end

-- ══════════════════════════════════════
-- MODO AFK
-- Desliza pra cima (cfg.afk.height studs) em velocidade limitada e FICA PARADO lá
-- (HumanoidRootPart ancorado), onde o Rake não alcança. Ao desligar, desce do mesmo
-- jeito e solta. Fica ligado após morrer: sobe de novo no respawn.
-- AUTOMÁTICO (cfg.afk.auto): sobe sozinho quando a vida cai abaixo de hpBelow com o Rake
-- a até rakeWithin studs; desce quando o Rake está a mais de backWhenFar studs (na
-- horizontal) e a vida voltou a 80%.
-- ══════════════════════════════════════
local afk = { active = false, busy = false, origin = nil, refresh = nil, autoUp = false }

function afk.step()
    local ch  = lp.Character
    local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
    local hum = ch and ch:FindFirstChildOfClass("Humanoid")
    if not hrp or not hum or hum.Health <= 0 then
        afk.active, afk.origin = false, nil
        return
    end
    if afk.busy then return end

    -- automático
    if cfg.afk.auto then
        local _, rhrp = getRake()
        local frac = hum.Health / math.max(hum.MaxHealth, 1)
        if not cfg.afk.enabled then
            if rhrp and frac < cfg.afk.hpBelow
                and (rhrp.Position - hrp.Position).Magnitude <= cfg.afk.rakeWithin then
                cfg.afk.enabled = true
                afk.autoUp = true
                if afk.refresh then afk.refresh() end
                log("AFK automático: vida baixa e Rake perto, subindo.")
            end
        elseif afk.autoUp and afk.active then
            local far = (not rhrp) or flat(rhrp.Position - hrp.Position).Magnitude > cfg.afk.backWhenFar
            if far and frac >= 0.8 then
                cfg.afk.enabled = false
                afk.autoUp = false
                if afk.refresh then afk.refresh() end
                log("AFK automático: Rake longe e vida ok, descendo.")
            end
        end
    end

    if cfg.afk.enabled and not afk.active then
        afk.busy   = true
        afk.origin = hrp.Position
        log("AFK: subindo...")
        local ok = glideTo("afk", hrp.Position + Vector3.new(0, cfg.afk.height, 0), cfg.afk.speed,
            function() return not cfg.afk.enabled end, nil)
        local ch2  = lp.Character
        local hrp2 = ch2 and ch2:FindFirstChild("HumanoidRootPart")
        if ok and cfg.afk.enabled and hrp2 then
            hrp2.Anchored = true
            afk.active    = true
            log("AFK: no alto e parado.")
        elseif cfg.afk.enabled then
            cfg.afk.enabled = false   -- você mexeu no analógico durante a subida: cancela
            afk.autoUp = false
            if afk.refresh then afk.refresh() end
            log("AFK cancelado.")
        end
        afk.busy = false

    elseif not cfg.afk.enabled and (afk.active or afk.origin) then
        afk.busy = true
        if afk.active then
            hrp.Anchored = false
            afk.active   = false
        end
        local o = afk.origin
        afk.origin = nil
        if o then
            log("AFK: descendo...")
            glideTo("afk", o + Vector3.new(0, 3, 0), cfg.afk.speed, nil, nil)
        end
        afk.busy = false
    end
end

-- ══════════════════════════════════════
-- PRIORIDADE DO JOGADOR
-- A mira da UV larga a câmera e o personagem quando VOCÊ assume:
--   • você arrastou a câmera (metade direita da tela / mouse) -> cfg.yield.camera s
--   • você está andando pra LONGE do Rake -> solta a mira (fugir tem prioridade)
-- ══════════════════════════════════════
local steering   -- (charHRP, rakeHRP, hum) -> devo largar a mira?, você está andando?
do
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

    function steering(charHRP, rakeHRP, hum)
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
end

-- ══════════════════════════════════════
-- INPUT REAL (celular e PC)
-- Tool:Activate() só dispara o evento LOCAL — o servidor não recebe o clique.
-- CELULAR (cfg.input.touch): o clique vai como TOQUE (SendTouchEvent) e NUNCA cai pro
--   mouse: evento de mouse faz o Roblox trocar pros controles de teclado/mouse e o
--   analógico para de valer. O toque cai à direita da tela, longe do analógico e do pulo.
-- PC: mouse (VirtualInputManager ou mouse1press do executor).
-- O ponto do clique desvia da janela do script se ela estiver no caminho.
-- Activate só como último recurso.
-- ══════════════════════════════════════
local heldVia, heldSince = nil, 0   -- heldVia: "touch" | "mouse" enquanto o botão está apertado
local mouseButton, inputHold, toolDown, toolUp, clickOnce, tapGui
do
    local TOUCH_ID = 9

    local function clearOfWindow(x, y)
        if win and win.Visible then
            local p, s = win.AbsolutePosition, win.AbsoluteSize
            if x >= p.X - 8 and x <= p.X + s.X + 8 and y >= p.Y - 8 and y <= p.Y + s.Y + 8 then
                local vs = camera.ViewportSize
                if p.X + s.X + 40 < vs.X then
                    x = math.floor(p.X + s.X + 30)
                elseif p.X - 40 > 0 then
                    x = math.floor(p.X - 30)
                else
                    y = math.floor(math.min(vs.Y - 20, p.Y + s.Y + 30))
                end
            end
        end
        return x, y
    end

    local function viewPoint(fx, fy)
        local vs = camera.ViewportSize
        return clearOfWindow(math.floor(vs.X * fx), math.floor(vs.Y * fy))
    end

    local function sendTouch(down)
        if not vim then
            warnOnce("novim", "Cliques: VirtualInputManager indisponível neste executor (caio em Tool:Activate).")
            return false
        end
        local x, y = viewPoint(0.80, 0.45)
        return (pcall(function()
            vim:SendTouchEvent(TOUCH_ID, down and 0 or 2, x, y)
        end))
    end

    local function sendMouse(down)
        local x, y = viewPoint(0.5, 0.55)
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
        warnOnce("nomouse", "Cliques: sem VirtualInputManager nem mouse1press (caio em Tool:Activate).")
        return false
    end

    function mouseButton(down)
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

    -- mantém o toque "vivo" enquanto segura
    function inputHold()
        if heldVia ~= "touch" or not vim then return end
        local x, y = viewPoint(0.80, 0.45)
        pcall(function() vim:SendTouchEvent(TOUCH_ID, 1, x, y) end)
    end

    function toolDown(tool)
        if not mouseButton(true) then
            pcall(function() tool:Activate() end)
        end
    end

    function toolUp(tool)
        if not mouseButton(false) then
            pcall(function() if tool then tool:Deactivate() end end)
        end
    end

    function clickOnce(tool)
        toolDown(tool)
        task.wait(0.05)
        toolUp(tool)
    end

    -- toque/clique de verdade no centro de um botão da tela (último recurso pra GUIs)
    function tapGui(btn)
        if not vim then return end
        local pos, size = btn.AbsolutePosition, btn.AbsoluteSize
        local x = math.floor(pos.X + size.X / 2)
        local y = math.floor(pos.Y + size.Y / 2)
        pcall(function()
            if UserInputService.TouchEnabled then
                vim:SendTouchEvent(10, 0, x, y)
                task.wait(0.05)
                vim:SendTouchEvent(10, 2, x, y)
            else
                vim:SendMouseButtonEvent(x, y, 0, true, game, 0)
                task.wait(0.05)
                vim:SendMouseButtonEvent(x, y, 0, false, game, 0)
            end
        end)
    end
end

-- ══════════════════════════════════════
-- STUNSTICK TRIGGERBOT
-- Você aponta a câmera pro Rake e, com o stick equipado e o Rake no alcance, ele
-- bate por você. NÃO trava a câmera.
--
-- Contra "hit no ar" (modo estrito, padrão):
--  • alcance REAL curto (7 studs) que se ajusta sozinho: acertou -> pode subir, errou ->
--    desce (stickResult); o acerto é detectado por queda de vida do Rake ou por ele
--    parar de repente (stun).
--  • distância AGORA também tem que estar perto (reach + strictMargin), não só a prevista.
--  • mesma altura (maxDy) e sem parede no meio (linha de visão; partes sem colisão
--    — gatilhos, efeitos — não bloqueiam).
--  • pré-golpe só quando o Rake está VINDO na sua direção e já perto (approach).
--  • o corpo vira pro Rake no instante do golpe (faceOnSwing).
--  • 2 erros seguidos: pausa de 1,5s, alcance menor e sem pré-golpe por 6s.
-- Não existe garantia de 0 golpes no ar (o servidor decide o acerto); isso reduz ao
-- máximo e se corrige sozinho. A aba Log mostra acertos/erros.
--
-- Técnica de HIGH PING (preswing): o servidor avalia o golpe quando o clique chega
-- lá, ~ping depois, e o dano só sai ~windup depois do clique. O script prevê onde o
-- Rake e você vão estar daqui a `lead` s e bate quando a distância PREVISTA entra no
-- alcance. Ajuste fino: pingScale (bate tarde -> suba; cedo demais -> desça), windup
-- e maxLead.
-- ══════════════════════════════════════
local stickCD = false
local tryStick
do
    local stickFaceUntil, stickPending = 0, nil
    local stickStats = { hit = 0, miss = 0 }
    local stickStreak, stickPauseUntil, preswingOffUntil = 0, 0, 0

    local losParams = RaycastParams.new()
    losParams.FilterType = Enum.RaycastFilterType.Exclude
    losParams.RespectCanCollide = true

    local function hasLineOfSight(charHRP, rakeHRP)
        losParams.FilterDescendantsInstances = { lp.Character, rakeHRP.Parent }
        local origin = charHRP.Position + Vector3.new(0, 1.5, 0)
        return workspace:Raycast(origin, rakeHRP.Position - origin, losParams) == nil
    end

    -- retorna: menor entre a distância agora e a prevista no momento do hit, e a distância agora
    local function strikeDistance(rakeHRP, charHRP)
        local c    = cfg.stick
        local dNow = distTo(charHRP, rakeHRP)
        if not c.preswing or os.clock() < preswingOffUntil or dNow > c.reach + c.approach then
            return dNow, dNow
        end

        local rv   = rakeVelocity(rakeHRP)
        local toMe = charHRP.Position - rakeHRP.Position
        local closing = (toMe.Magnitude > 0.1) and rv:Dot(toMe.Unit) or 0
        if closing < 3 then return dNow, dNow end   -- não está vindo: sem antecipar

        local lead = math.clamp(getPing() / 1000 * c.pingScale + c.windup + c.extraLead, 0, c.maxLead)
        local rf   = rakeHRP.Position + rv * lead
        local mf   = charHRP.Position + charHRP.AssemblyLinearVelocity * lead
        return math.min(dNow, (rf - mf).Magnitude), dNow
    end

    -- confere se o último golpe acertou e ajusta o alcance
    local function stickResult(now, rakeHRP)
        local p = stickPending
        if not p then return end
        local age = now - p.at
        local rh  = rakeHRP.Parent and rakeHRP.Parent:FindFirstChildOfClass("Humanoid")
        local c   = cfg.stick

        local hit = (rh ~= nil and rh.Health < p.hp - 0.01)
            or (p.speed > 6 and age > 0.15 and rkVel.Magnitude < 1.5)

        if hit then
            stickPending = nil
            stickStats.hit += 1
            stickStreak = 0
            if c.learn then c.reach = math.min(c.reachMax, math.max(c.reach, p.d + 0.3)) end
        elseif age > 1.0 then
            stickPending = nil
            stickStats.miss += 1
            stickStreak += 1
            if c.learn then c.reach = math.max(c.reachMin, c.reach - 0.4) end
            if stickStreak >= c.missStreak then
                stickStreak      = 0
                stickPauseUntil  = now + c.missPause
                preswingOffUntil = now + 6
                if c.learn then c.reach = math.max(c.reachMin, c.reach - 0.5) end
                log(string.format("Stick: %d erros seguidos, pausa e alcance %.1f.", c.missStreak, c.reach))
            end
        else
            return
        end

        local n = stickStats.hit + stickStats.miss
        if n % 4 == 0 then
            log(string.format("Stick: %d acertos / %d erros (alcance %.1f).", stickStats.hit, stickStats.miss, c.reach))
        end
    end

    function tryStick(tool, rakeHRP, charHRP)
        local c = cfg.stick
        if not c.enabled then return end
        local now = os.clock()

        -- corpo virado pro Rake durante a janela do golpe (só o giro)
        if now < stickFaceUntil then
            faceTarget(charHRP, rakeHRP.Position + rakeVelocity(rakeHRP) * 0.1)
        end

        stickResult(now, rakeHRP)
        if stickCD or now < stickPauseUntil then return end

        local dEff, dNow = strikeDistance(rakeHRP, charHRP)
        if dEff > c.reach then return end

        if c.strict then
            if dNow > c.reach + c.strictMargin then return end
            if math.abs(rakeHRP.Position.Y - charHRP.Position.Y) > c.maxDy then return end
            if c.losCheck and not hasLineOfSight(charHRP, rakeHRP) then return end
        end

        -- só bate se VOCÊ está mirando no Rake (câmera apontada pra ele)
        local cone = math.clamp(math.deg(math.atan(c.hitRadius / math.max(dEff, 1))), c.minCone, c.maxCone)
        if aimError(rakeHRP.Position) > cone then return end

        stickCD = true
        if c.faceOnSwing then stickFaceUntil = now + c.faceFor end

        local delay = c.minDelay + math.random() * math.max(c.maxDelay - c.minDelay, 0)
        task.delay(delay, function()
            -- reconfere na hora do golpe: se você virou pra outro lado ou o Rake saiu, não bate
            if alive and tool.Parent == lp.Character and rakeHRP.Parent and charHRP.Parent then
                local d2, d2now = strikeDistance(rakeHRP, charHRP)
                local ok = d2 <= c.reach + 1 and aimError(rakeHRP.Position) <= cone * 1.5
                if ok and c.strict and d2now > c.reach + c.strictMargin + 1 then ok = false end
                if ok then
                    if c.faceOnSwing then
                        faceTarget(charHRP, rakeHRP.Position + rakeVelocity(rakeHRP) * 0.1)
                    end
                    clickOnce(tool)
                    local rh = rakeHRP.Parent:FindFirstChildOfClass("Humanoid")
                    stickPending = {
                        at    = os.clock(),
                        hp    = rh and rh.Health or 0,
                        speed = rkVel.Magnitude,
                        d     = distTo(charHRP, rakeHRP),
                    }
                end
            end
            task.wait(c.cooldown)
            stickCD = false
        end)
    end
end

-- ══════════════════════════════════════
-- UV TRIGGERBOT
-- Ativa sozinho: UV equipada + Rake no alcance. Só segurar o item.
-- Mira na cabeça (um pouco acima). Segurar o toque na tela pode NÃO ligar a UV no
-- celular, então a UV é ligada por um destes métodos e o script CONFERE se a luz acendeu:
--   tap      toque rápido (liga/desliga a cada toque)
--   hold     toque segurado
--   fire     dispara direto os eventos Activated/Deactivated do item
--   activate Tool:Activate()
-- No modo "auto" testa um por um (2 tentativas cada) até a luz ligar, grava o que
-- funcionou e usa sempre; se a luz apagar (superaquecimento) liga de novo. Pra desligar
-- ao sair do alcance usa o mesmo método. A aba Log mostra o método que ligou e, ao
-- equipar o item, a estrutura dele (diagnóstico).
-- ══════════════════════════════════════
local uvHeld  = false   -- quero a UV ligada (em alcance)
local uvState = { idx = 1, attempts = 0, confirmed = false, lastAct = 0, assumedOn = false }
local uvStop, uvAbandon, diagTool, tryUV
do
    local UV_ORDER   = { "tap", "hold", "fire", "activate" }
    local lastUvHold = 0
    local uvLightCache = { tool = nil, at = 0, list = {} }

    local function uvMethod()
        if cfg.uv.method == "auto" then return UV_ORDER[uvState.idx] end
        return cfg.uv.method
    end

    -- true = luz ligada, false = desligada, nil = não achei luz pra conferir
    local function uvLightOn(tool)
        local now = os.clock()
        if uvLightCache.tool ~= tool or now - uvLightCache.at > 0.5 then
            local list = {}
            for _, d in ipairs(tool:GetDescendants()) do
                if d:IsA("Light") then list[#list + 1] = d end
            end
            if #list == 0 then
                local ch = lp.Character
                if ch then
                    for _, d in ipairs(ch:GetDescendants()) do
                        if d:IsA("Light") then
                            local n  = d.Name:lower()
                            local pn = d.Parent and d.Parent.Name:lower() or ""
                            if n:find("uv", 1, true) or pn:find("uv", 1, true) then list[#list + 1] = d end
                        end
                    end
                end
            end
            uvLightCache.tool, uvLightCache.at, uvLightCache.list = tool, now, list
        end
        local list = uvLightCache.list
        if #list == 0 then return nil end
        for _, l in ipairs(list) do
            if l.Parent and l.Enabled and l.Brightness > 0 then return true end
        end
        return false
    end

    local function uvFireConns(tool, ev)
        if not getConns then
            warnOnce("nogetconns", "UV: método 'evento' precisa de getconnections (este executor não tem).")
            return false
        end
        return (pcall(function()
            for _, c in ipairs(getConns(tool[ev])) do c:Fire() end
        end))
    end

    local function uvEngage(tool, method)
        if method == "tap" then
            task.spawn(clickOnce, tool)
        elseif method == "hold" then
            if heldVia then
                -- já estava segurando e a luz não ligou: solta e aperta de novo
                toolUp(tool)
                task.delay(0.08, function()
                    if alive and uvHeld and tool.Parent == lp.Character then toolDown(tool) end
                end)
            else
                toolDown(tool)
            end
        elseif method == "fire" then
            if not uvFireConns(tool, "Activated") then pcall(function() tool:Activate() end) end
        else
            pcall(function() tool:Activate() end)
        end
    end

    local function uvDisengage(tool, method, lit)
        if method == "tap" then
            if tool and lit ~= false then task.spawn(clickOnce, tool) end   -- toque desliga
        elseif method == "hold" then
            toolUp(tool)
        elseif method == "fire" then
            if tool and not uvFireConns(tool, "Deactivated") then pcall(function() tool:Deactivate() end) end
        else
            pcall(function() if tool then tool:Deactivate() end end)
        end
        if heldVia then toolUp(tool) end
    end

    -- desliga a UV (a ferramenta ainda é a UV)
    local function uvRelease(tool)
        if not (uvHeld or uvState.assumedOn) then return end
        uvHeld = false
        local lit
        if tool then lit = uvLightOn(tool) end
        uvDisengage(tool, uvMethod(), lit)
        uvState.assumedOn = false
        uvState.attempts  = 0
    end

    -- larga tudo sem acionar nada (trocou de item, morreu, etc.)
    function uvAbandon()
        uvHeld = false
        uvState.assumedOn = false
        uvState.attempts  = 0
        if heldVia then mouseButton(false) end
    end

    function uvStop(tool)
        if tool and matchesAny(tool.Name, UV_NAMES) then uvRelease(tool) else uvAbandon() end
    end

    -- diagnóstico do item equipado: o que tem dentro (scripts, remotes, luzes...) -> Log
    function diagTool(tool)
        log("Item: " .. tool.Name .. " (" .. tool.ClassName .. ")")
        local n = 0
        for _, d in ipairs(tool:GetDescendants()) do
            if d:IsA("LuaSourceContainer") or d:IsA("RemoteEvent") or d:IsA("RemoteFunction")
                or d:IsA("BindableEvent") or d:IsA("Light") or d:IsA("Beam")
                or d:IsA("ParticleEmitter") or d:IsA("Sound") then
                n += 1
                if n <= 12 then log("  " .. d.ClassName .. ": " .. d.Name) end
            end
        end
        local attrs = {}
        for k, v in pairs(tool:GetAttributes()) do attrs[#attrs + 1] = k .. "=" .. tostring(v) end
        if #attrs > 0 then log("  atributos: " .. table.concat(attrs, ", ")) end
        local lit = uvLightOn(tool)
        log("  luz: " .. (lit == nil and "nenhuma achada" or (lit and "ligada" or "desligada")))
    end

    function tryUV(tool, rake, rakeHRP, charHRP, dt, hum)
        local c = cfg.uv
        if not c.enabled then
            uvRelease(tool)
            return
        end

        local d    = distTo(charHRP, rakeHRP)
        local lead = getPing() / 1000 + 0.05
        local dFut = ((rakeHRP.Position + rakeVelocity(rakeHRP) * lead) - charHRP.Position).Magnitude
        if math.min(d, dFut) > c.range then
            uvRelease(tool)
            return
        end

        -- mira (cede quando você assume)
        local yielded, moving = steering(charHRP, rakeHRP, hum)
        if not yielded then
            local aimPos = getTargetPoint(rake, rakeHRP, c)
            aimAt(aimPos, c.smooth, dt)
            if c.face and not moving then faceTarget(charHRP, aimPos) end
        end

        -- liga a UV e confere se acendeu
        local now    = os.clock()
        local method = uvMethod()
        uvHeld = true

        if method == "hold" and heldVia and now - lastUvHold >= 0.25 then
            lastUvHold = now
            inputHold()
        end

        local lit = uvLightOn(tool)
        if lit == true then
            if not uvState.confirmed then
                uvState.confirmed = true
                log("UV: ligou (método " .. method .. ").")
            end
            uvState.attempts  = 0
            uvState.assumedOn = true
            return
        end

        if now - uvState.lastAct < c.actEvery then return end

        if lit == false and c.method == "auto" and not uvState.confirmed
            and uvState.attempts >= c.tryPerMethod then
            if heldVia then toolUp(tool) end
            uvState.idx      = uvState.idx % #UV_ORDER + 1
            uvState.attempts = 0
            method = uvMethod()
            log("UV: não ligou, tentando método " .. method .. ".")
        end

        if lit == nil then
            -- sem luz pra conferir: um único acionamento por vez em alcance
            if uvState.assumedOn then return end
            uvState.assumedOn = true
        end

        uvEngage(tool, method)
        uvState.attempts += 1
        uvState.lastAct   = now
    end
end

-- ══════════════════════════════════════
-- STAMINA INFINITA
-- Acha a stamina de 3 jeitos (nessa ordem): NumberValue/IntValue com "stamina" no
-- nome (player, personagem, PlayerGui, ReplicatedStorage), atributo com "stamina"
-- (player/personagem/humanoid) e, se nada disso existir, tabela com campo "Stamina"
-- na memória (getgc, 1x por vida — pode engasgar 1-2s). Segura o valor no máximo visto:
-- (1) na hora que o jogo diminui (sinal de mudança), e (2) 3x por frame (Stepped,
-- Heartbeat e RenderStepped). Ao respawnar procura de novo. Se o servidor controla a
-- stamina de verdade, isso não tem como funcionar — a aba Log diz o que foi achado.
-- ══════════════════════════════════════
local stam = { refs = {}, scanning = false, lastScan = 0, gcDone = false }
do
    local function stamDrop(r)
        if r.conn then
            pcall(function() r.conn:Disconnect() end)
            r.conn = nil
        end
    end

    local function stamAttach(r)
        if r.kind == "value" then
            r.conn = r.obj:GetPropertyChangedSignal("Value"):Connect(function()
                if not (alive and cfg.stamina.enabled) then return end
                local cur = r.obj.Value
                if cur >= r.max then r.max = cur else r.obj.Value = r.max end
            end)
        elseif r.kind == "attr" then
            r.conn = r.obj:GetAttributeChangedSignal(r.key):Connect(function()
                if not (alive and cfg.stamina.enabled) then return end
                local cur = r.obj:GetAttribute(r.key)
                if type(cur) == "number" then
                    if cur >= r.max then r.max = cur else r.obj:SetAttribute(r.key, r.max) end
                end
            end)
        end
    end

    local function stamName(n)
        n = n:lower()
        return n:find("stamina", 1, true) ~= nil
            and not n:find("max", 1, true)
            and not n:find("regen", 1, true)
            and not n:find("drain", 1, true)
            and not n:find("cost", 1, true)
            and not n:find("rate", 1, true)
            and not n:find("gui", 1, true)
            and not n:find("bar", 1, true)
    end

    function stam.dropAll()
        for _, r in ipairs(stam.refs) do stamDrop(r) end
    end

    function stam.scan()
        if stam.scanning then return end
        stam.scanning = true
        stam.lastScan = os.clock()

        local found = {}
        local ch  = lp.Character
        local hum = ch and ch:FindFirstChildOfClass("Humanoid")
        local roots = { lp, ch, lp:FindFirstChild("PlayerGui"), ReplicatedStorage }

        local n = 0
        for _, r in ipairs(roots) do
            if r then
                for _, d in ipairs(r:GetDescendants()) do
                    n += 1
                    if n % 2000 == 0 then task.wait() end
                    if (d:IsA("NumberValue") or d:IsA("IntValue")) and stamName(d.Name) then
                        local mx = d.Value
                        for _, s in ipairs(d.Parent:GetChildren()) do
                            if (s:IsA("NumberValue") or s:IsA("IntValue")) then
                                local sl = s.Name:lower()
                                if sl:find("max", 1, true) and sl:find("stamina", 1, true) then mx = math.max(mx, s.Value) end
                            end
                        end
                        found[#found + 1] = { kind = "value", obj = d, max = mx, label = d:GetFullName() }
                    end
                end
            end
        end

        for _, o in ipairs({ lp, ch, hum }) do
            if o then
                local attrs = o:GetAttributes()
                local mx
                for k, v in pairs(attrs) do
                    local kl = k:lower()
                    if type(v) == "number" and kl:find("max", 1, true) and kl:find("stamina", 1, true) then mx = v end
                end
                for k, v in pairs(attrs) do
                    if type(v) == "number" and stamName(k) then
                        found[#found + 1] = { kind = "attr", obj = o, key = k, max = math.max(v, mx or 0), label = o.Name .. "@" .. k }
                    end
                end
            end
        end

        if #found == 0 and getgc and cfg.stamina.useGc and not stam.gcDone then
            stam.gcDone = true
            log("Stamina: varrendo a memória (pode engasgar 1-2s)...")
            task.wait(0.1)
            local ok, list = pcall(getgc, true)
            if ok and type(list) == "table" then
                local i = 0
                for _, t in ipairs(list) do
                    i += 1
                    if i % 3000 == 0 then task.wait() end
                    if type(t) == "table" then
                        for _, key in ipairs({ "Stamina", "stamina", "CurrentStamina", "currentStamina" }) do
                            local v = rawget(t, key)
                            if type(v) == "number" and v >= 0 and v <= 1000 then
                                found[#found + 1] = { kind = "tbl", obj = t, key = key, max = v, label = "tabela." .. key }
                                break
                            end
                        end
                        if #found >= 8 then break end
                    end
                end
            end
        end

        stam.dropAll()
        for _, r in ipairs(found) do stamAttach(r) end
        stam.refs = found
        stam.scanning = false
        if #found == 0 then
            log("Stamina: não achei valor/atributo/tabela (pode ser controlada pelo servidor).")
        else
            for i, r in ipairs(found) do
                if i <= 4 then log("Stamina: segurando " .. tostring(r.label)) end
            end
        end
    end

    function stam.step()
        if not cfg.stamina.enabled then return end
        for i = #stam.refs, 1, -1 do
            local r = stam.refs[i]
            local ok = true
            if r.kind == "value" then
                if r.obj.Parent then
                    local cur = r.obj.Value
                    if cur >= r.max then r.max = cur else r.obj.Value = r.max end
                else
                    ok = false
                end
            elseif r.kind == "attr" then
                if r.obj.Parent then
                    local cur = r.obj:GetAttribute(r.key)
                    if type(cur) == "number" then
                        if cur >= r.max then r.max = cur else r.obj:SetAttribute(r.key, r.max) end
                    else
                        ok = false
                    end
                else
                    ok = false
                end
            else
                local cur = rawget(r.obj, r.key)
                if type(cur) == "number" then
                    if cur >= r.max then r.max = cur else rawset(r.obj, r.key, r.max) end
                else
                    ok = false
                end
            end
            if not ok then
                stamDrop(r)
                table.remove(stam.refs, i)
            end
        end
        if #stam.refs == 0 and not stam.scanning and os.clock() - stam.lastScan > 3 then
            task.spawn(stam.scan)
        end
    end

    local function stamTick()
        if cfg.stamina.enabled then safe(stam.step) end
    end
    bind(RunService.Stepped, stamTick)
    bind(RunService.RenderStepped, stamTick)

    bind(lp.CharacterAdded, function()
        stam.dropAll()
        stam.refs     = {}
        stam.lastScan = 0
        stam.gcDone   = false
        afk.active, afk.origin = false, nil
    end)
end

-- ══════════════════════════════════════
-- SEM DANO DE QUEDA
-- Pouso suave: quando você cai rápido (> minSpeed) e o chão está a menos de
-- ~lookAhead s de distância, a velocidade vertical vira landSpeed. O dano de queda
-- da maioria dos jogos é medido pela velocidade no pouso, então some.
-- ══════════════════════════════════════
local fallStep
do
    local fallRay = RaycastParams.new()
    fallRay.FilterType = Enum.RaycastFilterType.Exclude

    function fallStep(charHRP)
        local c = cfg.fall
        if not c.enabled then return end
        local vel = charHRP.AssemblyLinearVelocity
        if vel.Y > -c.minSpeed then return end
        fallRay.FilterDescendantsInstances = { lp.Character }
        local dist = math.abs(vel.Y) * c.lookAhead + 3
        local hit  = workspace:Raycast(charHRP.Position, Vector3.new(0, -dist, 0), fallRay)
        if hit then
            charHRP.AssemblyLinearVelocity = Vector3.new(vel.X, -c.landSpeed, vel.Z)
        end
    end
end

-- ══════════════════════════════════════
-- HOOK DE REMOTES + TRAP
-- Um único hook de __namecall (precisa de hookmetamethod; fica inerte ao descarregar):
--  • opcional: bloqueia remotes com "fall" no nome (dano de queda enviado pelo cliente)
--  • aprendizado do trap: durante a janela de 12s grava as chamadas FireServer/InvokeServer
--    que levam posição (Vector3/CFrame) — é a chamada que coloca o trap no mapa.
-- "Trap no Rake" repete essa chamada trocando a posição pela do Rake (no chão). Sem remote
-- aprendido, usa o plano B: mira nos pés do Rake e clica (só serve se o jogo usa a mira).
-- ══════════════════════════════════════
local installHook, startLearnTrap, trapOnRake
do
    local learn = { active = false, untilT = 0, calls = {}, saved = nil }
    local hookInstalled = false

    function installHook()
        if hookInstalled then return true end
        if not (hookmetamethod and getnamecallmethod and newcclosure) then
            log("Hook: esse executor não tem hookmetamethod (bloqueio de queda e aprender trap indisponíveis).")
            return false
        end
        local ok, err = pcall(function()
            local old
            old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
                if alive then
                    -- só funções/índices aqui dentro: um :método() trocaria o namecall atual
                    local m = getnamecallmethod()
                    if (m == "FireServer" or m == "InvokeServer")
                        and typeof(self) == "Instance"
                        and not (checkcaller and checkcaller()) then
                        if cfg.fall.enabled and cfg.fall.blockRemote
                            and string.find(string.lower(self.Name), "fall", 1, true) then
                            return nil
                        end
                        if learn.active and os.clock() < learn.untilT then
                            local cn = self.ClassName
                            if cn == "RemoteEvent" or cn == "RemoteFunction" then
                                local args   = table.pack(...)
                                local hasPos = false
                                for i = 1, args.n do
                                    local t = typeof(args[i])
                                    if t == "Vector3" or t == "CFrame" then hasPos = true end
                                end
                                if hasPos then
                                    learn.calls[#learn.calls + 1] = { remote = self, method = m, args = args }
                                    if #learn.calls > 6 then table.remove(learn.calls, 1) end
                                end
                            end
                        end
                    end
                end
                return old(self, ...)
            end))
        end)
        if ok then
            hookInstalled = true
            log("Hook instalado.")
            return true
        end
        log("Hook falhou: " .. tostring(err))
        return false
    end

    function startLearnTrap()
        if not installHook() then return end
        learn.calls  = {}
        learn.active = true
        learn.untilT = os.clock() + 12
        log("Trap: aprendendo por 12s. Coloque UM trap agora, na mão.")
        task.delay(12.2, function()
            learn.active = false
            local chosen
            for _, c in ipairs(learn.calls) do
                if string.find(string.lower(c.remote.Name), "trap", 1, true) then chosen = c end
            end
            chosen = chosen or learn.calls[#learn.calls]
            if not chosen then
                log("Trap: não capturei nenhuma chamada com posição. Tente de novo.")
                return
            end
            learn.saved = chosen
            local types = {}
            for i = 1, chosen.args.n do types[#types + 1] = typeof(chosen.args[i]) end
            log("Trap: aprendi " .. chosen.remote:GetFullName() .. " (" .. table.concat(types, ", ") .. ").")
        end)
    end

    local function findTrapTool()
        local function scan(c)
            if not c then return nil end
            for _, t in ipairs(c:GetChildren()) do
                if t:IsA("Tool") and hasAny(t.Name:lower(), cfg.trap.nameMatch) then return t end
            end
            return nil
        end
        return scan(lp.Character) or scan(lp:FindFirstChild("Backpack"))
    end

    -- ponto no chão embaixo do Rake (um pouco à frente, pelo movimento dele)
    local function trapGroundPos()
        local rake, rhrp = getRake()
        if not rhrp then return nil end
        local pos = rhrp.Position + rakeVelocity(rhrp) * 0.15
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances = { rake, lp.Character }
        local hit = workspace:Raycast(pos + Vector3.new(0, 2, 0), Vector3.new(0, -25, 0), params)
        return hit and hit.Position or (pos - Vector3.new(0, 3, 0))
    end

    function trapOnRake()
        local _, rhrp = getRake()
        if not rhrp then
            log("Trap: Rake não encontrado.")
            return false
        end
        local ch   = lp.Character
        local hum  = ch and ch:FindFirstChildOfClass("Humanoid")
        local tool = findTrapTool()
        if tool and hum and tool.Parent ~= ch then
            pcall(function() hum:EquipTool(tool) end)
            task.wait(0.15)
        end
        local g = trapGroundPos()
        if not g then return false end

        local saved = learn.saved
        if saved and saved.remote.Parent then
            local args = table.pack(table.unpack(saved.args, 1, saved.args.n))
            for i = 1, args.n do
                local a = args[i]
                local t = typeof(a)
                if t == "Vector3" then
                    args[i] = g
                elseif t == "CFrame" then
                    args[i] = CFrame.new(g) * (a - a.Position)
                end
            end
            local ok, err = pcall(function()
                if saved.method == "InvokeServer" then
                    saved.remote:InvokeServer(table.unpack(args, 1, args.n))
                else
                    saved.remote:FireServer(table.unpack(args, 1, args.n))
                end
            end)
            log(ok and "Trap: enviei o trap pro Rake (remote aprendido)." or ("Trap: o remote falhou: " .. tostring(err)))
            return ok
        end

        if not tool then
            log("Trap: sem item de trap (nome com 'trap') e sem remote aprendido.")
            return false
        end
        camera.CFrame = CFrame.lookAt(camera.CFrame.Position, g)
        task.wait(0.05)
        clickOnce(tool)
        log("Trap: usei mira + clique (aprenda o remote pra posicionar exato).")
        return true
    end
end

-- ══════════════════════════════════════
-- LOOP PRINCIPAL
-- ══════════════════════════════════════
local wsWarned = {}
do
    local debugPrinted, baseWS = {}, nil

    local function heartbeatBody(dt)
        -- trava de segurança: botão/toque virtual nunca fica preso apertado
        if heldVia and not uvHeld and os.clock() - heldSince > 0.6 then
            mouseButton(false)
        end

        safe(stam.step)

        local char = lp.Character
        if not char then
            uvAbandon()
            return
        end
        local charHRP = char:FindFirstChild("HumanoidRootPart")
        local hum     = char:FindFirstChildOfClass("Humanoid")
        if not charHRP or (hum and hum.Health <= 0) then
            uvAbandon()
            return
        end

        safe(fallStep, charHRP)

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
                    log(string.format("%s: o PRÓPRIO JOGO reduziu sua WalkSpeed ao usar (%.0f -> %.0f). Não vem do script.", nm, baseWS, ws))
                end
            end
        end

        local rake, rakeHRP = getRake()
        if rakeHRP then
            updateRakeVel(rakeHRP, dt)
        else
            rkReset()
        end

        if tool and not debugPrinted[tool.Name] then
            debugPrinted[tool.Name] = true
            log("Tool equipada detectada: " .. tool.Name)
            if matchesAny(tool.Name, UV_NAMES) or matchesAny(tool.Name, STICK_NAMES)
                or hasAny(tool.Name:lower(), cfg.trap.nameMatch) then
                task.spawn(diagTool, tool)
            end
        end

        if not rake or not rakeHRP or not tool then
            uvStop(tool)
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
            uvAbandon()   -- trocou de item: ao voltar pra UV ela liga de novo
        end
    end

    bind(RunService.Heartbeat, function(dt)
        safe(heartbeatBody, dt)
    end)
end

-- ══════════════════════════════════════
-- TRACKER — distância real do Rake
-- Acha o texto do Tracker pelo CONTEÚDO, não por nome:
--   "signal" sem número  -> tela sem sinal (ex.: "Lost signal")
--   número + "studs"     -> leitura do jogo (fica intacta)
-- ══════════════════════════════════════
local espFolder  -- criado na seção de ESP; usado aqui pra scanRoot ignorar
local labelGui   -- nomes do ESP (ScreenGui próprio)
local trackerLabels = {}   -- [label] = conexão do GetPropertyChangedSignal
local scanTracker, trackerCount
do
    local trackerTpl  = {}   -- [label] = { prefixo, sufixo } aprendido do texto do jogo
    local trackerOurs = {}   -- [label] = último texto que NÓS escrevemos

    local function isLostText(low)
        return low:find("signal", 1, true) ~= nil and low:find("%d") == nil
    end

    local function isStudsText(low)
        return low:find("studs", 1, true) ~= nil and low:find("%d") ~= nil
    end

    function trackerCount()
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
        log("Tracker encontrado: " .. lbl:GetFullName())
        patchTracker(lbl)
    end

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
                and not (labelGui and d:IsDescendantOf(labelGui))
                and not (espFolder and d:IsDescendantOf(espFolder)) then
                local low = d.Text:lower()
                if isLostText(low) or isStudsText(low) then
                    registerTracker(d)
                end
            end
        end
    end

    local lastWide = 0
    function scanTracker()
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
end

-- ══════════════════════════════════════
-- ESP (brilho + nome na tela)
-- Os NOMES são TextLabels de uma ScreenGui nossa, posicionados na tela com
-- WorldToViewportPoint (BillboardGui em CoreGui sumia em alguns executores: só o brilho
-- aparecia). Mesma ScreenGui da janela, então se a janela aparece, o nome aparece.
-- ══════════════════════════════════════
local primaryPart, syncKind, tickKinds
local kinds  = {}
local looted = setmetatable({}, { __mode = "k" })
local flareKind, senseKind, supplyKind
do
    local okParent = pcall(function()
        espFolder = Instance.new("Folder")
        espFolder.Name = "VantaEsp"
        espFolder.Parent = (gethui and gethui()) or game:GetService("CoreGui")
    end)
    if not okParent or not espFolder or not espFolder.Parent then
        espFolder = espFolder or Instance.new("Folder")
        espFolder.Name = "VantaEsp"
        espFolder.Parent = pg
    end

    do
        local e = pg:FindFirstChild("VantaLabels")
        if e then e:Destroy() end
    end
    labelGui = Instance.new("ScreenGui")
    labelGui.Name           = "VantaLabels"
    labelGui.ResetOnSpawn   = false
    labelGui.IgnoreGuiInset = true
    labelGui.DisplayOrder   = 4
    labelGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    labelGui.Parent         = pg

    local function isThing(inst)
        return inst:IsA("Tool") or inst:IsA("Model") or inst:IsA("BasePart")
    end

    function primaryPart(inst)
        if inst:IsA("BasePart") then return inst end
        if inst:IsA("Tool") then
            local h = inst:FindFirstChild("Handle")
            if h and h:IsA("BasePart") then return h end
        end
        if inst:IsA("Model") and inst.PrimaryPart then return inst.PrimaryPart end
        return inst:FindFirstChildWhichIsA("BasePart", true)
    end

    -- a lootbox de verdade é VISÍVEL e de tamanho normal; marcadores/spawns invisíveis (como o
    -- "Lootbox 67 studs em cima da caverna") não passam
    local function visibleEnough(inst)
        local part = primaryPart(inst)
        if not part then return false end
        local vis = part.Transparency < 0.9
        if not vis and inst:IsA("Model") then
            for _, d in ipairs(inst:GetDescendants()) do
                if d:IsA("BasePart") and d.Transparency < 0.9 then
                    vis = true
                    break
                end
            end
        end
        if not vis then return false end
        local mag = part.Size.Magnitude
        return mag >= 1.5 and mag <= 40
    end

    local function makeKind(def)
        local K = { def = def, items = {}, scanned = false, logged = false }

        function K.remove(inst)
            local e = K.items[inst]
            if not e then return end
            K.items[inst] = nil
            pcall(function() e.hl:Destroy() end)
            pcall(function() e.txt:Destroy() end)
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

            local txt = Instance.new("TextLabel")
            txt.AnchorPoint            = Vector2.new(0.5, 1)
            txt.Size                   = UDim2.fromOffset(220, 18)
            txt.BackgroundTransparency = 1
            txt.TextColor3             = def.color
            txt.TextStrokeColor3       = Color3.new(0, 0, 0)
            txt.TextStrokeTransparency = 0.25
            txt.Font                   = Enum.Font.GothamBold
            txt.TextSize               = 13
            txt.Text                   = def.label or inst.Name
            txt.Visible                = false
            txt.ZIndex                 = 3
            txt.Parent                 = labelGui

            K.items[inst] = { hl = hl, txt = txt, show = false, lift = 3 }

            if def.logAdd and (def.logAdd ~= "first" or not K.logged) then
                K.logged = true
                log((def.label or "ESP") .. " detectado: " .. inst:GetFullName())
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

    function syncKind(K)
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

    local function hasInteractable(inst)
        return inst:FindFirstChildWhichIsA("ProximityPrompt", true) ~= nil
            or inst:FindFirstChildWhichIsA("ClickDetector", true) ~= nil
    end

    flareKind = makeKind({
        enabled = function() return cfg.flare.enabled or (cfg.farm.enabled and cfg.farm.includeFlare) end,
        show    = function() return cfg.flare.enabled end,
        color   = cfg.flare.color,
        label   = "Flare Gun",
        logAdd  = true,
        match   = function(inst)
            return isThing(inst) and hasAny(inst.Name:lower(), cfg.flare.match)
        end,
    })

    senseKind = makeKind({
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

    -- Lootbox: nome de caixa + visível + (tem prompt/clique OU é "strong" e apareceu agora).
    -- Antes qualquer coisa invisível com "supply" no nome virava ESP (o falso positivo da caverna).
    supplyKind = makeKind({
        enabled = function() return cfg.supply.esp or cfg.open.enabled or cfg.sniper.enabled end,
        show    = function() return cfg.supply.esp end,
        color   = cfg.supply.color,
        label   = "LOOTBOX",
        logAdd  = true,
        dead    = function(inst) return looted[inst] == true end,
        valid   = visibleEnough,
        match   = function(inst, dynamic)
            if looted[inst] then return false end
            if not (inst:IsA("Model") or inst:IsA("BasePart")) then return false end
            local n          = inst.Name:lower()
            local strongName = hasAny(n, cfg.supply.strong)
            local weakName   = hasAny(n, cfg.supply.weak)
            if not (strongName or weakName) then return false end
            if hasAny(n, cfg.supply.exclude) then return false end
            if not visibleEnough(inst) then return false end
            if hasInteractable(inst) then return true end
            return (strongName and dynamic) and true or false
        end,
    })

    bind(workspace.DescendantAdded, function(d)
        for _, K in ipairs(kinds) do
            if K.def.enabled() then K.consider(d, true) end
        end
        -- peças/prompts de uma caixa chegam DEPOIS do Model: reavalia os ancestrais
        -- (antes, um Model que ainda estava vazio na hora ficava descartado pra sempre)
        if supplyKind.def.enabled()
            and (d:IsA("ProximityPrompt") or d:IsA("ClickDetector") or d:IsA("BasePart")) then
            local m = d.Parent
            for _ = 1, 4 do
                if not m or m == workspace then break end
                if m:IsA("Model") or m:IsA("BasePart") then supplyKind.consider(m, true) end
                m = m.Parent
            end
        end
    end)

    function tickKinds()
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
                        or (def.dead and def.dead(inst))
                        or (def.valid and not def.valid(inst)) then
                        K.remove(inst)
                    else
                        local part = primaryPart(inst)
                        if part then
                            local dist = chrp and (part.Position - chrp.Position).Magnitude
                            local vis  = showAll and (radius == nil or (dist ~= nil and dist <= radius))
                            vis = vis and true or false
                            e.part = part
                            e.lift = part.Size.Y / 2 + 1.5
                            e.show = vis
                            if e.hl.Enabled ~= vis then e.hl.Enabled = vis end
                            if vis and dist then
                                e.txt.Text = string.format("%s · %d studs",
                                    def.label or inst.Name, math.floor(dist + 0.5))
                            end
                        else
                            e.show = false
                        end
                    end
                end
            end
        end
    end

    -- posiciona os nomes na tela (todo frame)
    bind(RunService.RenderStepped, function()
        local cam = workspace.CurrentCamera
        if not cam then return end
        for _, K in ipairs(kinds) do
            for _, e in pairs(K.items) do
                local part = e.part
                if e.show and part and part.Parent then
                    local v, onScreen = cam:WorldToViewportPoint(part.Position + Vector3.new(0, e.lift, 0))
                    if onScreen and v.Z > 0 then
                        e.txt.Position = UDim2.fromOffset(v.X, v.Y)
                        e.txt.Visible  = true
                    else
                        e.txt.Visible = false
                    end
                else
                    e.txt.Visible = false
                end
            end
        end
    end)
end

-- ══════════════════════════════════════
-- LOOTBOX: abrir instantâneo + SNIPER (item no instante)
-- Exporta (lootbox.*): step, poll, resetTools, diag, fire, touch, busy, learnName
-- ══════════════════════════════════════
local lootbox = {}
do
    local crateState = setmetatable({}, { __mode = "k" })

    -- viagem do sniper (modos glide/walk): de onde saiu, como, se está andando, quando terminou
    local sniperOrigin = nil   -- Vector3
    local sniperMode   = "glide"
    local sniperTrip   = false
    local sniperDoneAt = 0

    -- gatilhos do sniper por tela (ver sniperGuiTick)
    local guiDirtyAt, guiHotUntil, guiLastTry = 0, 0, 0
    local guiAttempts = setmetatable({}, { __mode = "k" })

    local function markLooted(crate)
        looted[crate] = true
        supplyKind.remove(crate)
    end

    -- volta ao ponto de origem (deslizando ou andando, conforme a ida)
    local function sniperReturn()
        if not sniperOrigin or sniperTrip then return end
        local o = sniperOrigin
        sniperOrigin = nil
        sniperTrip   = true
        task.spawn(function()
            if sniperMode == "glide" then
                glideTo("sniper", o + Vector3.new(0, 2, 0), cfg.tp.speed, nil, nil)
            else
                walkTo("sniper", o, 4, 40, nil, nil)
            end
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

    -- prompts/cliques e Tools dentro da caixa (cache de 0,6s; zerado quando algo novo aparece nela)
    local function crateScan(crate, st)
        local now = os.clock()
        if st.scan and now - st.scanAt < 0.6 then return st.scan end
        local inter, tools = {}, {}
        for _, d in ipairs(crate:GetDescendants()) do
            if d:IsA("ProximityPrompt") or d:IsA("ClickDetector") then
                inter[#inter + 1] = d
            elseif d:IsA("Tool") then
                local h = d:FindFirstChild("Handle")
                if h and h:IsA("BasePart") then tools[#tools + 1] = { tool = d, handle = h } end
            end
        end
        st.scan, st.scanAt = { inter = inter, tools = tools }, now
        return st.scan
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

    -- HoldDuration = 0 (instantâneo) sempre. Só dispara se você está no alcance do prompt
    -- (ou cfg.open.reach, se você subir). `anyDist` ignora o alcance (modo "pull").
    local function fireInteractable(d, anyDist)
        if d:IsA("ProximityPrompt") then
            pcall(function()
                d.HoldDuration        = 0
                d.RequiresLineOfSight = false
            end)
        end

        if not anyDist then
            local dist  = interactableDist(d)
            local maxd  = d.MaxActivationDistance or 10
            local reach = cfg.open.reach or 0
            if not dist or dist > math.max(maxd, reach) + 2 then return false end
            if reach > 0 and maxd < reach then
                pcall(function() d.MaxActivationDistance = reach end)
            end
        end

        if d:IsA("ProximityPrompt") then
            local n = (promptTries[d] or 0) + 1
            promptTries[d] = n
            if fireprompt and n % 2 == 1 then
                pcall(fireprompt, d)
            else
                if not fireprompt then
                    warnOnce("nofireprompt", "Prompts: este executor não tem fireproximityprompt; uso InputHoldBegin/End (só funciona com o prompt aparecendo na tela, ou seja, perto).")
                end
                pcall(function()
                    d:InputHoldBegin()
                    task.wait(0.1)
                    d:InputHoldEnd()
                end)
            end
        else
            if fireclick then
                pcall(fireclick, d)
            else
                warnOnce("nofireclick", "Cliques: este executor não tem fireclickdetector.")
            end
        end
        return true
    end

    local function touchPart(hrp, part)
        if fireTouch then
            pcall(function()
                fireTouch(hrp, part, 0)
                fireTouch(hrp, part, 1)
            end)
        else
            warnOnce("nofiretouch", "Toque forçado: este executor não tem firetouchinterest (coletar de longe não funciona; use DESLIZA ou ANDA).")
        end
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

    -- diagnóstico: todos os prompts/cliques até 80 studs de você -> Log (um toque, tira print)
    local function diagPrompts()
        local ch = lp.Character
        if not (ch and ch:FindFirstChild("HumanoidRootPart")) then return end
        log("Diag: prompts/cliques até 80 studs de você...")
        local list, n = {}, 0
        for _, d in ipairs(workspace:GetDescendants()) do
            n += 1
            if n % 4000 == 0 then task.wait() end
            if d:IsA("ProximityPrompt") or d:IsA("ClickDetector") then
                local dist = interactableDist(d)
                if dist and dist <= 80 then list[#list + 1] = { d = d, dist = dist } end
            end
        end
        table.sort(list, function(a, b) return a.dist < b.dist end)
        if #list == 0 then
            log("  nada perto (a lootbox abre por tecla ou tela?)")
            return
        end
        for i = 1, math.min(#list, 8) do
            local d  = list[i].d
            local up = d.Parent
            local path = up and up.Name or "?"
            if up and up.Parent and up.Parent ~= workspace then path = up.Parent.Name .. "/" .. path end
            local extra = ""
            if d:IsA("ProximityPrompt") then
                extra = string.format(" '%s'/'%s' hold=%.1f", d.ActionText, d.ObjectText, d.HoldDuration)
            end
            log(string.format("  %s %s %dst%s", d:IsA("ProximityPrompt") and "PP" or "CD", path, math.floor(list[i].dist), extra))
        end
    end

    -- APRENDER NOME: fique perto da lootbox e aperte o botão. Pega o prompt/clique mais
    -- perto (até 30 studs), sobe até o Model da caixa e adiciona o nome dela à lista de
    -- nomes da lootbox. Resolve o caso de a lootbox ter um nome que a lista padrão não tem.
    local BAD_NAMES = { model = true, part = true, folder = true, meshpart = true, handle = true, base = true }

    local function learnName()
        local ch  = lp.Character
        local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
        if not hrp then return end
        log("Lootbox: procurando o prompt/clique mais perto (30 studs)...")
        local bestD, bestRoot = 30, nil
        local n = 0
        for _, d in ipairs(workspace:GetDescendants()) do
            n += 1
            if n % 4000 == 0 then task.wait() end
            if d:IsA("ProximityPrompt") or d:IsA("ClickDetector") then
                local dist = interactableDist(d)
                if dist and dist < bestD then
                    local m, root = d.Parent, nil
                    while m and m ~= workspace do
                        if m:IsA("Model") or m:IsA("BasePart") then root = m end
                        local pr = m.Parent
                        if pr == workspace or (pr and pr:IsA("Folder")) then break end
                        m = pr
                    end
                    if root then bestD, bestRoot = dist, root end
                end
            end
        end
        if not bestRoot then
            log("  nenhum prompt/clique perto. Chegue mais perto da lootbox (ou use o Diagnóstico).")
            return
        end
        local name = bestRoot.Name:lower()
        if #name < 3 or BAD_NAMES[name] then
            log("  nome genérico ('" .. bestRoot.Name .. "'): não dá pra aprender por nome.")
            return
        end
        local exists = false
        for _, s in ipairs(cfg.supply.strong) do
            if s == name then exists = true end
        end
        if not exists then cfg.supply.strong[#cfg.supply.strong + 1] = name end
        for i = #cfg.supply.exclude, 1, -1 do
            if cfg.supply.exclude[i] == name then table.remove(cfg.supply.exclude, i) end
        end
        log("Lootbox: aprendi o nome '" .. bestRoot.Name .. "' (a " .. math.floor(bestD)
            .. " studs). Ligue o ESP/abrir/sniper pra ela aparecer.")
        supplyKind.clear()
        supplyKind.scanned = false
        syncKind(supplyKind)
    end

    -- SNIPER por evento: item que você quer caiu no chão -> toca/aciona na hora, repetindo
    -- por ~2s (a disputa é por milissegundos)
    local function snipeTool(d)
        if not (alive and cfg.sniper.enabled) then return end
        local id = itemFor(d.Name)
        if not id or not cfg.sniper.items[id] then return end
        if d.Parent and Players:GetPlayerFromCharacter(d.Parent) then return end
        if d:IsDescendantOf(lp) then return end
        local h = d:WaitForChild("Handle", 0.3)
        if not (h and h:IsA("BasePart")) then return end
        local ch  = lp.Character
        local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
        if not hrp or (h.Position - hrp.Position).Magnitude > cfg.sniper.groundRange then return end
        log("Sniper: " .. d.Name .. " apareceu, pegando.")
        for _ = 1, 40 do
            if not (alive and d.Parent and not d:IsDescendantOf(lp)) then break end
            touchPart(hrp, h)
            for _, p in ipairs(d:GetDescendants()) do
                if p:IsA("ProximityPrompt") then fireInteractable(p) end
            end
            task.wait(0.05)
        end
    end

    -- algo novo apareceu no workspace: Tool no chão (sniper) / invalida o cache da lootbox
    bind(workspace.DescendantAdded, function(d)
        if not alive then return end
        if cfg.sniper.enabled and d:IsA("Tool") then task.spawn(snipeTool, d) end
        if cfg.sniper.enabled or cfg.open.enabled then
            for crate in pairs(supplyKind.items) do
                local st = crateState[crate]
                if st and d:IsDescendantOf(crate) then st.scanAt = 0 end
            end
        end
    end)

    local promptSeen, promptLogs = {}, 0
    local lastAuto = setmetatable({}, { __mode = "k" })

    bind(ProximityPromptService.PromptShown, function(p)
        if not alive then return end

        -- sniper: prompt de um item que você quer -> dispara na hora (HoldDuration 0)
        if cfg.sniper.enabled then
            local id = itemFor(p.ObjectText .. " " .. p.ActionText)
            if id and cfg.sniper.items[id] then
                pcall(function() p.HoldDuration = 0 end)
                if fireInteractable(p) then log("Sniper: pegando " .. id .. " (prompt).") end
                return
            end
        end

        if not cfg.open.enabled then return end

        if promptLogs < 25 and not promptSeen[p] then
            promptSeen[p] = true
            promptLogs += 1
            log(string.format("Prompt: %s | Action='%s' Object='%s' Hold=%.2f",
                p:GetFullName(), p.ActionText, p.ObjectText, p.HoldDuration))
        end

        if isCratePrompt(p) and not itemFor(p.ObjectText .. " " .. p.ActionText) then
            pcall(function() p.HoldDuration = 0 end)
            local now = os.clock()
            if now - (lastAuto[p] or 0) >= 0.5 then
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

    -- qual item é esse botão? (nome, texto, textos/nomes dos filhos, nome dos pais)
    local function guiItemId(d)
        local id = itemFor(d.Name)
        if id then return id end
        if d:IsA("TextButton") and d.Text ~= "" then
            id = itemFor(d.Text)
            if id then return id end
        end
        for _, c in ipairs(d:GetDescendants()) do
            if (c:IsA("TextLabel") or c:IsA("TextButton")) and c.Text ~= "" then
                id = itemFor(c.Text)
                if id then return id end
            end
            id = itemFor(c.Name)
            if id then return id end
        end
        local p = d.Parent
        for _ = 1, 2 do
            if p and p ~= pg then
                id = itemFor(p.Name)
                if id then return id end
                p = p.Parent
            end
        end
        return nil
    end

    -- cache por botão (resultado "não é item" vale 0,1s: o texto pode ser preenchido depois)
    local guiIdCache = setmetatable({}, { __mode = "k" })
    local function cachedItemId(d)
        local now = os.clock()
        local c   = guiIdCache[d]
        if c and (c.id or now - c.at < 0.1) then return c.id end
        local id = guiItemId(d)
        guiIdCache[d] = { id = id, at = now }
        return id
    end

    local function guiCandidates()
        local out = {}
        for _, d in ipairs(pg:GetDescendants()) do
            if (d:IsA("TextButton") or d:IsA("ImageButton"))
                and not (sg and d:IsDescendantOf(sg)) then
                local id = cachedItemId(d)
                if id and guiShown(d) and not inShopGui(d) then
                    out[#out + 1] = { id = id, obj = d, rank = ITEM_INDEX[id] }
                end
            end
        end
        return out
    end

    -- tentativas 1-2: firesignal + conexões (rápido); 3+: alterna com toque/clique de verdade
    local function clickGui(btn, attempt)
        local events = { "MouseButton1Down", "MouseButton1Click", "Activated", "MouseButton1Up" }
        if attempt >= 3 and attempt % 2 == 1 then
            tapGui(btn)
            return
        end
        if fireSignal then
            pcall(fireSignal, btn.MouseButton1Down, 0, 0)
            pcall(fireSignal, btn.MouseButton1Click)
            pcall(fireSignal, btn.Activated)
            pcall(fireSignal, btn.MouseButton1Up, 0, 0)
        end
        if getConns and (attempt <= 2 or not fireSignal) then
            for _, ev in ipairs(events) do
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

    local function crateNear(radius)
        local ch  = lp.Character
        local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
        if not hrp then return false end
        for crate in pairs(supplyKind.items) do
            local part = primaryPart(crate)
            if part and (part.Position - hrp.Position).Magnitude <= radius then return true end
        end
        return false
    end

    -- SNIPER por tela: quando a tela de escolha da lootbox aparece (qualquer botão novo na
    -- PlayerGui abre uma janela de 2s), escaneia a cada frame (até 0,08s) e clica no item
    -- que você quer no mesmo instante. Só age com lootbox por perto (ou com 3+ botões de
    -- item na tela, que é cara de tela de escolha).
    bind(pg.DescendantAdded, function(d)
        if cfg.sniper.enabled and d:IsA("GuiObject")
            and not (sg and d:IsDescendantOf(sg))
            and not (labelGui and d:IsDescendantOf(labelGui)) then
            guiDirtyAt = os.clock()
        end
    end)

    local function sniperGuiTick()
        if not (cfg.sniper.enabled and alive) then return end
        local now = os.clock()
        if now - guiDirtyAt > 2 and now > guiHotUntil then return end
        if now - guiLastTry < 0.08 then return end
        guiLastTry = now

        local cands = guiCandidates()
        if #cands == 0 then return end
        if not (crateNear(cfg.supply.guiRadius) or #cands >= 3) then return end
        local g = bestPick(cands)
        if not g then return end

        local n = (guiAttempts[g.obj] or 0) + 1
        guiAttempts[g.obj] = n
        if n == 1 then log("Sniper: " .. g.id .. " na tela, clicando.") end
        guiHotUntil = now + 2
        clickGui(g.obj, n)
    end

    bind(RunService.Heartbeat, function()
        safe(sniperGuiTick)
    end)

    local function dumpCrate(crate)
        log("Lootbox pousou: " .. crate:GetFullName())
        local n = 0
        for _, d in ipairs(crateInteractables(crate)) do
            n += 1
            if n > 8 then break end
            local extra = ""
            if d:IsA("ProximityPrompt") then
                extra = string.format(" Action='%s' Object='%s' Hold=%.2f Dist=%d",
                    d.ActionText, d.ObjectText, d.HoldDuration, d.MaxActivationDistance)
            end
            log("  " .. d.ClassName .. " em " .. d.Parent.Name .. extra)
        end
        if n == 0 then
            log("  nenhum prompt/clique dentro da lootbox (abre por tecla/remote?)")
        end
    end

    -- caminho por polling (prompts/Tools dentro da caixa) + movimento nos modos glide/walk
    local function sniperAct(crate, part, dist, st, ch, sc)
        if not anySniperItem() then return end
        if st.gaveUp then return end

        local hrp = ch:FindFirstChild("HumanoidRootPart")
        if not hrp then return end
        if afk.active or afk.busy then return end
        local now  = os.clock()
        local mode = cfg.sniper.mode

        -- glide/walk: vai até a lootbox ("stay" não move você)
        if mode ~= "stay" and dist > 8 and not st.arrived then
            local _, rhrp = getRake()
            if rhrp and (rhrp.Position - part.Position).Magnitude < cfg.sniper.rakeSafe then
                if not st.rakeWarned then
                    st.rakeWarned = true
                    log("Sniper: Rake perto da lootbox, esperando.")
                end
                return
            end
            st.rakeWarned = nil

            if not st.walking and not sniperTrip and now >= (st.nextWalk or 0) then
                st.walking, st.nextWalk = true, now + 2
                sniperTrip   = true
                sniperMode   = mode
                sniperDoneAt = now
                local setOrigin = false
                if not sniperOrigin then
                    sniperOrigin = hrp.Position
                    setOrigin    = true
                end
                task.spawn(function()
                    local function abort()
                        return cfg.sniper.mode ~= mode or not cfg.sniper.enabled
                            or looted[crate] or not crate.Parent
                    end
                    local reached, busy
                    if mode == "glide" then
                        reached, busy = glideTo("sniper", part.Position + Vector3.new(0, 3, 0),
                            cfg.tp.speed, abort, cfg.sniper.rakeSafe)
                    else
                        reached, busy = walkTo("sniper", part.Position, 6, 30, abort, cfg.sniper.rakeSafe)
                    end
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
                            log("Sniper: não consegui chegar na lootbox.")
                        end
                    end
                end)
            end
            return
        end

        st.armedAt = st.armedAt or now
        if now - st.armedAt > cfg.sniper.maxTime then
            if not st.gaveUp then
                st.gaveUp = true
                log("Sniper: sem sucesso nessa lootbox.")
                sniperReturn()
            end
            return
        end

        local canOpen = now - (st.lastOpen or 0) >= 1
        local cands   = {}
        local opened  = false

        for _, d in ipairs(sc.inter) do
            local id = itemOfInteractable(d, crate)
            if id then
                cands[#cands + 1] = { id = id, obj = d, rank = ITEM_INDEX[id] }
            elseif canOpen then
                opened = true
                fireInteractable(d)
            end
        end
        for _, t in ipairs(sc.tools) do
            local id = itemFor(t.tool.Name)
            if id then
                cands[#cands + 1] = { id = id, obj = t.handle, rank = ITEM_INDEX[id], isTool = true }
            end
        end
        if opened then
            st.lastOpen = now
            if not st.openLogged then
                st.openLogged = true
                log("Sniper: abrindo a lootbox.")
            end
        end

        local pick = bestPick(cands)
        if pick then
            if pick.isTool then
                touchPart(hrp, pick.obj)
            else
                fireInteractable(pick.obj)
            end
        end
    end

    function lootbox.step()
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
                    local sc = crateScan(crate, st)

                    -- abrir instantâneo: HoldDuration 0 em todo prompt da lootbox, sempre
                    if cfg.open.enabled or cfg.sniper.enabled then
                        for _, d in ipairs(sc.inter) do
                            if d:IsA("ProximityPrompt") and d.HoldDuration ~= 0 then
                                pcall(function()
                                    d.HoldDuration        = 0
                                    d.RequiresLineOfSight = false
                                end)
                            end
                        end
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
                        sniperAct(crate, part, dist, st, ch, sc)
                    elseif cfg.open.enabled and dist <= cfg.open.range
                        and now - (st.lastOpen or 0) >= 0.3 then
                        st.lastOpen = now
                        for _, d in ipairs(sc.inter) do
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
        guiHotUntil, guiDirtyAt = 0, 0   -- pegou: para de clicar na tela
        local ch   = lp.Character
        local chrp = ch and ch:FindFirstChild("HumanoidRootPart")
        if not chrp then return end
        for crate in pairs(supplyKind.items) do
            local part = primaryPart(crate)
            if part and (part.Position - chrp.Position).Magnitude <= cfg.supply.lootRadius then
                log("Item pego perto da lootbox (" .. t.Name .. "): saiu do ESP.")
                markLooted(crate)
                sniperReturn()
            end
        end
    end

    function lootbox.poll()
        local now = collectTools()
        if knownTools then
            for t in pairs(now) do
                if not knownTools[t] then onToolGained(t) end
            end
        end
        knownTools = now
    end

    function lootbox.resetTools() knownTools = nil end
    function lootbox.busy() return sniperOrigin ~= nil or sniperTrip end

    lootbox.diag      = diagPrompts
    lootbox.learnName = learnName
    lootbox.fire      = fireInteractable
    lootbox.touch     = touchPart
end

-- ══════════════════════════════════════
-- AUTO SCRAP
-- "pull"  (padrão): toque forçado (firetouchinterest) + prompts/cliques de ONDE VOCÊ ESTÁ.
--         Não move nem o personagem nem os scraps (mover o scrap até você era o que dava
--         flag quando você passava em cima). Poucos por vez (batch/0,5s).
-- "glide": desliza (velocidade limitada) até cada scrap, coleta e volta no fim.
-- "walk":  anda até cada scrap (o mais seguro, e o mais lento).
-- A flare gun entra junto se cfg.farm.includeFlare.
-- Exporta (farm.*): step, ret, hasOrigin
-- ══════════════════════════════════════
local farm = {}
do
    local farmSkip     = setmetatable({}, { __mode = "k" })
    local farmOriginCF = nil   -- CFrame
    local farmWarnAt   = 0

    local function farmTargets()
        local list = {}
        for inst in pairs(senseKind.items) do list[#list + 1] = inst end
        if cfg.farm.includeFlare then
            for inst in pairs(flareKind.items) do list[#list + 1] = inst end
        end
        return list
    end

    local function farmReturn()
        if not farmOriginCF then return end
        local cf = farmOriginCF
        farmOriginCF = nil
        if cfg.farm.mode == "glide" then
            glideTo("farm", cf.Position + Vector3.new(0, 2, 0), cfg.tp.speed, function() return afk.active end, nil)
        else
            walkTo("farm", cf.Position, 4, 45, nil, nil)
        end
    end

    -- coleta um alvo: toque forçado na parte principal + prompts/cliques (nada é movido)
    local function collectRemote(inst, part, hrp, anyDist)
        lootbox.touch(hrp, part)
        for _, d in ipairs(inst:GetDescendants()) do
            if d:IsA("ProximityPrompt") or d:IsA("ClickDetector") then
                lootbox.fire(d, anyDist)
            end
        end
    end

    local function pickFarmTarget(chrp, rhrp, list, now)
        local best, bestPart, bestD
        for _, inst in ipairs(list) do
            if inst.Parent and (farmSkip[inst] or 0) < now then
                local part = primaryPart(inst)
                if part then
                    local safeFromRake = true
                    if rhrp and (part.Position - rhrp.Position).Magnitude < cfg.farm.rakeSafe then
                        safeFromRake = false
                    end
                    if safeFromRake then
                        local d = (part.Position - chrp.Position).Magnitude
                        if not bestD or d < bestD then
                            best, bestPart, bestD = inst, part, d
                        end
                    end
                end
            end
        end
        return best, bestPart
    end

    -- modo pull: sem mover nada
    local function pullStep(chrp)
        local now  = os.clock()
        local list = farmTargets()
        local n    = 0
        for _, inst in ipairs(list) do
            if inst.Parent and (farmSkip[inst] or 0) < now then
                local part = primaryPart(inst)
                if part then
                    collectRemote(inst, part, chrp, true)
                    farmSkip[inst] = now + 4   -- se ainda existir, tenta de novo em 4s
                    n += 1
                    if n >= cfg.farm.batch then break end
                end
            end
        end
        if #list == 0 and now - farmWarnAt > 15 then
            farmWarnAt = now
            log("Auto Scrap: nenhum alvo detectado (procuro nomes com 'scrap' e 'flare').")
        end
    end

    -- modos glide / walk
    local function moveStep(chrp)
        if lootbox.busy() or afk.active or afk.busy then return end

        local _, rhrp = getRake()
        if rhrp and (rhrp.Position - chrp.Position).Magnitude < cfg.farm.pauseNearRake then
            farmReturn()
            return
        end

        local now  = os.clock()
        local list = farmTargets()
        local best, bestPart = pickFarmTarget(chrp, rhrp, list, now)

        if not best then
            if cfg.farm.returnWhenDone then
                farmReturn()
            else
                farmOriginCF = nil
            end
            if #list == 0 and now - farmWarnAt > 15 then
                farmWarnAt = now
                log("Auto Scrap: nenhum alvo detectado (procuro nomes com 'scrap' e 'flare').")
            end
            return
        end

        if not farmOriginCF then farmOriginCF = chrp.CFrame end

        local function abort()
            return not (cfg.farm.enabled and best.Parent) or afk.active
        end

        local reached, busy
        if cfg.farm.mode == "glide" then
            reached, busy = glideTo("farm", bestPart.Position + Vector3.new(0, 2, 0),
                cfg.tp.speed, abort, cfg.farm.pauseNearRake)
        else
            reached, busy = walkTo("farm", bestPart.Position, 3, 20, abort, cfg.farm.pauseNearRake)
        end
        if busy then return end

        local ch2   = lp.Character
        local chrp2 = ch2 and ch2:FindFirstChild("HumanoidRootPart")
        local close = false
        if chrp2 and best.Parent and bestPart.Parent then
            close = (bestPart.Position - chrp2.Position).Magnitude <= 8
            if close then
                collectRemote(best, bestPart, chrp2, false)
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

    function farm.step()
        local ch   = lp.Character
        local chrp = ch and ch:FindFirstChild("HumanoidRootPart")
        local hum  = ch and ch:FindFirstChildOfClass("Humanoid")
        if not chrp or not hum or hum.Health <= 0 then return end

        if cfg.farm.mode == "pull" then
            pullStep(chrp)
        else
            moveStep(chrp)
        end
    end

    function farm.ret() farmReturn() end
    function farm.hasOrigin() return farmOriginCF ~= nil end
end

-- UNLOAD
unload = function()
    if not alive then return end
    alive = false   -- walkTo/glideTo, threads e o hook de remote param/ficam inertes sozinhos

    -- solta o personagem se o AFK estava ativo
    pcall(function()
        local hrp = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
        if hrp and afk.active then hrp.Anchored = false end
    end)
    afk.active = false

    uvStop(getEquippedTool())
    if heldVia then mouseButton(false) end

    stam.dropAll()
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    table.clear(conns)

    for _, c in pairs(trackerLabels) do pcall(function() c:Disconnect() end) end
    table.clear(trackerLabels)

    for _, K in ipairs(kinds) do K.clear() end
    pcall(function() espFolder:Destroy() end)
    pcall(function() labelGui:Destroy() end)
    if sg then pcall(function() sg:Destroy() end) end

    if env.VANTA_UNLOAD == unload then env.VANTA_UNLOAD = nil end
end

-- ══════════════════════════════════════
-- GUI + LOOPS (tudo dentro de um bloco: os locals daqui não contam no limite do arquivo)
-- ══════════════════════════════════════
do
    do
        local e = pg:FindFirstChild("VantaGui")
        if e then e:Destroy() end
    end

    sg = Instance.new("ScreenGui")
    sg.Name           = "VantaGui"
    sg.ResetOnSpawn   = false
    sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    sg.Parent         = pg

    local WIN_W, WIN_H = 350, 326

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

    local pageNames = { "Combate", "ESP", "Supply", "Pontos", "Extra", "Trap", "Log" }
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
        b.Size             = UDim2.new(0, 46, 0, 26)
        b.Position         = UDim2.new(0, 10 + (i - 1) * 48, 0, 38)
        b.BorderSizePixel  = 0
        b.Text             = n
        b.Font             = Enum.Font.GothamBold
        b.TextSize         = 9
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

    -- botão que alterna entre opções (método da UV, modos) ou executa uma ação
    local function makeCycle(parent, x, y, w, getText, cycle)
        local b = Instance.new("TextButton", parent)
        b.Size             = UDim2.new(0, w, 0, 24)
        b.Position         = UDim2.new(0, x, 0, y)
        b.BackgroundColor3 = Color3.fromRGB(60, 38, 120)
        b.TextColor3       = Color3.fromRGB(235, 225, 255)
        b.BorderSizePixel  = 0
        b.Text             = getText()
        b.Font             = Enum.Font.Gotham
        b.TextSize         = 11
        b.AutoButtonColor  = true
        Instance.new("UICorner", b).CornerRadius = UDim.new(0, 7)
        bind(b.Activated, function()
            cycle()
            b.Text = getText()
        end)
    end

    local FULL_W = WIN_W - 20

    -- Combate
    makeToggle(pages["Combate"], "StunStick Triggerbot (estrito)", 0,
        function() return cfg.stick.enabled end,
        function(v) cfg.stick.enabled = v end)

    makeToggle(pages["Combate"], "UV Triggerbot", 40,
        function() return cfg.uv.enabled end,
        function(v)
            cfg.uv.enabled = v
            if not v then uvStop(getEquippedTool()) end
        end)

    makeChip(pages["Combate"], "Pré-golpe (ping)", 0, 82, 160,
        function() return cfg.stick.preswing end,
        function(v) cfg.stick.preswing = v end)

    makeChip(pages["Combate"], "Toque (celular)", 170, 82, 160,
        function() return cfg.input.touch end,
        function(v) cfg.input.touch = v end)

    local UVM_TXT = {
        auto     = "UV clique: AUTO (testa até ligar)",
        tap      = "UV clique: TOQUE (liga/desliga)",
        hold     = "UV clique: SEGURAR toque",
        fire     = "UV clique: DISPARAR evento do item",
        activate = "UV clique: Tool:Activate()",
    }
    local UVM_NEXT = { auto = "tap", tap = "hold", hold = "fire", fire = "activate", activate = "auto" }

    makeCycle(pages["Combate"], 0, 110, FULL_W,
        function() return UVM_TXT[cfg.uv.method] or UVM_TXT.auto end,
        function()
            uvStop(getEquippedTool())
            cfg.uv.method     = UVM_NEXT[cfg.uv.method] or "auto"
            uvState.idx       = 1
            uvState.attempts  = 0
            uvState.confirmed = false
        end)

    makeCycle(pages["Combate"], 0, 138, FULL_W,
        function() return "Diagnóstico do item equipado (vai pro Log)" end,
        function()
            local t = getEquippedTool()
            if t then task.spawn(diagTool, t) else log("Diag: equipe a UV ou o stick primeiro.") end
        end)

    makeLabel(pages["Combate"], "Stick: você mira, ele bate (só com alcance real, linha de visão e mesma altura). UV: só segurar — mira na cabeça e liga sozinha.", 168, 32)

    -- ESP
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

    makeToggle(pages["ESP"], "ESP lootbox (nome + dist.)", 120,
        function() return cfg.supply.esp end,
        function(v)
            cfg.supply.esp = v
            syncKind(supplyKind)
        end)

    -- Supply
    makeToggle(pages["Supply"], "Abrir lootbox instantâneo", 0,
        function() return cfg.open.enabled end,
        function(v)
            cfg.open.enabled = v
            syncKind(supplyKind)
        end)

    makeToggle(pages["Supply"], "Sniper (item no instante)", 40,
        function() return cfg.sniper.enabled end,
        function(v)
            cfg.sniper.enabled = v
            syncKind(supplyKind)
        end)

    local SNIPER_TXT = {
        stay  = "Sniper: PARADO (reage no instante, sem mover)",
        glide = "Sniper: DESLIZA até a lootbox",
        walk  = "Sniper: ANDA até a lootbox",
    }
    local SNIPER_NEXT = { stay = "glide", glide = "walk", walk = "stay" }

    makeCycle(pages["Supply"], 0, 80, FULL_W,
        function() return SNIPER_TXT[cfg.sniper.mode] end,
        function() cfg.sniper.mode = SNIPER_NEXT[cfg.sniper.mode] or "stay" end)

    for i, it in ipairs(ITEMS) do
        local col = (i - 1) % 3
        local row = math.floor((i - 1) / 3)
        makeChip(pages["Supply"], it.label, col * 112, 108 + row * 28, 106,
            function() return cfg.sniper.items[it.id] end,
            function(v) cfg.sniper.items[it.id] = v end)
    end

    makeCycle(pages["Supply"], 0, 170, 162,
        function() return "Aprender nome da lootbox" end,
        function() task.spawn(lootbox.learnName) end)

    makeCycle(pages["Supply"], 168, 170, 162,
        function() return "Diagnóstico (Log)" end,
        function() task.spawn(lootbox.diag) end)

    -- Pontos
    makeToggle(pages["Pontos"], "Auto Scrap (coletar)", 0,
        function() return cfg.farm.enabled end,
        function(v)
            cfg.farm.enabled = v
            syncKind(senseKind)
            syncKind(flareKind)
        end)

    makeToggle(pages["Pontos"], "Incluir Flare Gun", 40,
        function() return cfg.farm.includeFlare end,
        function(v)
            cfg.farm.includeFlare = v
            syncKind(flareKind)
        end)

    local FARM_TXT = {
        pull  = "Modo: TOCAR de onde você está (não move nada)",
        glide = "Modo: DESLIZA até cada scrap",
        walk  = "Modo: ANDA até cada scrap",
    }
    local FARM_NEXT = { pull = "glide", glide = "walk", walk = "pull" }

    makeCycle(pages["Pontos"], 0, 82, FULL_W,
        function() return FARM_TXT[cfg.farm.mode] end,
        function()
            if farm.hasOrigin() then farm.ret() end
            cfg.farm.mode = FARM_NEXT[cfg.farm.mode] or "pull"
        end)

    makeToggle(pages["Pontos"], "Voltar ao ponto inicial", 112,
        function() return cfg.farm.returnWhenDone end,
        function(v) cfg.farm.returnWhenDone = v end)

    makeLabel(pages["Pontos"], "TOCAR não move você nem os scraps (era mover o scrap que dava flag). DESLIZA usa velocidade limitada (cfg.tp.speed). ANDA é o mais seguro. Venda no Shop (Sell) pra virar pontos.", 152, 48)

    -- Extra
    makeToggle(pages["Extra"], "Stamina infinita", 0,
        function() return cfg.stamina.enabled end,
        function(v)
            cfg.stamina.enabled = v
            if v then
                stam.lastScan = 0
                if #stam.refs == 0 and not stam.scanning then task.spawn(stam.scan) end
            end
        end)

    makeToggle(pages["Extra"], "Sem dano de queda", 40,
        function() return cfg.fall.enabled end,
        function(v) cfg.fall.enabled = v end)

    afk.refresh = makeToggle(pages["Extra"], "AFK no alto (Rake não alcança)", 80,
        function() return cfg.afk.enabled end,
        function(v)
            cfg.afk.enabled = v
            if not v then afk.autoUp = false end
        end)

    makeChip(pages["Extra"], "AFK automático", 0, 122, 160,
        function() return cfg.afk.auto end,
        function(v) cfg.afk.auto = v end)

    makeChip(pages["Extra"], "Bloquear remote de queda", 170, 122, 160,
        function() return cfg.fall.blockRemote end,
        function(v)
            cfg.fall.blockRemote = v
            if v then installHook() end
        end)

    makeLabel(pages["Extra"], "AFK desliza pra cima e fica parado; o automático sobe com vida baixa + Rake perto e desce quando ele sai. Queda: amortece o pouso. Stamina: o Log diz o que foi achado; se o servidor controla, não funciona.", 152, 48)

    -- Trap
    makeCycle(pages["Trap"], 0, 0, FULL_W,
        function() return "1) Aprender trap (coloque 1 na mão, 12s)" end,
        function() task.spawn(startLearnTrap) end)

    makeCycle(pages["Trap"], 0, 30, FULL_W,
        function() return "2) Trap no Rake AGORA" end,
        function() task.spawn(trapOnRake) end)

    makeToggle(pages["Trap"], "Auto-trap (Rake perto)", 62,
        function() return cfg.trap.auto end,
        function(v) cfg.trap.auto = v end)

    makeLabel(pages["Trap"], "Passo 1: aperte Aprender e coloque um trap na mão — o script grava a chamada que posiciona o trap. Passo 2: o botão (ou o auto) repete a chamada com a posição do Rake no chão. Precisa de hookmetamethod; sem aprender, usa mira+clique (só serve se o jogo usa a mira). Veja o Log.", 106, 94)

    -- Log
    local logLbl = Instance.new("TextLabel", pages["Log"])
    logLbl.Size                   = UDim2.new(1, 0, 1, 0)
    logLbl.BackgroundTransparency = 1
    logLbl.Text                   = "(sem mensagens ainda)"
    logLbl.TextColor3             = Color3.fromRGB(170, 160, 205)
    logLbl.Font                   = Enum.Font.Code
    logLbl.TextSize               = 10
    logLbl.TextWrapped            = true
    logLbl.TextXAlignment         = Enum.TextXAlignment.Left
    logLbl.TextYAlignment         = Enum.TextYAlignment.Bottom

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

    -- ── LOOPS ──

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

            -- linha de diagnóstico: item -> papel | modo de clique | WalkSpeed atual | ping
            local tool    = getEquippedTool()
            local inpMode = cfg.input.touch and "toque" or "mouse"
            local ws      = hum and math.floor(hum.WalkSpeed + 0.5) or 0
            local slow    = next(wsWarned) and " | JOGO LENTO" or ""
            local pingTxt = math.floor(getPing() + 0.5) .. "ms"
            if tool then
                local role = matchesAny(tool.Name, STICK_NAMES) and "STICK"
                          or matchesAny(tool.Name, UV_NAMES)    and "UV"
                          or "ignorado"
                toolLbl.Text = tool.Name .. " -> " .. role .. " | " .. inpMode .. " | WS " .. ws .. " | " .. pingTxt .. slow
            else
                toolLbl.Text = "sem item | " .. inpMode .. " | WS " .. ws .. " | " .. pingTxt .. slow
            end

            -- aba Log: últimas mensagens
            if win.Visible and pages["Log"].Visible then
                local from = math.max(1, #logLines - 13)
                local out  = {}
                for i = from, #logLines do out[#out + 1] = logLines[i] end
                logLbl.Text = (#out > 0) and table.concat(out, "\n") or "(sem mensagens ainda)"
            end
            task.wait(0.4)
        end
    end)

    task.spawn(function()
        local since, warnedTracker = nil, false
        while alive do
            if cfg.tracker.enabled then
                since = since or os.clock()
                safe(scanTracker)
                if not warnedTracker and trackerCount() == 0 and os.clock() - since > 10 then
                    warnedTracker = true
                    log("Tracker: nenhum texto com 'signal' ou 'studs'. Equipa o Tracker e olha o Log.")
                end
            else
                since, warnedTracker = nil, false
            end
            task.wait(1)
        end
    end)

    task.spawn(function()
        while alive do
            safe(tickKinds)
            task.wait(0.2)
        end
    end)

    task.spawn(function()
        while alive do
            if cfg.open.enabled or cfg.sniper.enabled then
                safe(lootbox.step)
            end
            task.wait(cfg.sniper.enabled and 0.05 or 0.12)
        end
    end)

    task.spawn(function()
        while alive do
            if supplyKind.def.enabled() then
                safe(lootbox.poll)
            else
                lootbox.resetTools()
            end
            task.wait(0.25)
        end
    end)

    task.spawn(function()
        while alive do
            if cfg.farm.enabled then
                safe(farm.step)
                task.wait(cfg.farm.mode == "pull" and 0.5 or 0.05)
            else
                if farm.hasOrigin() then safe(farm.ret) end
                task.wait(0.3)
            end
        end
    end)

    -- AFK (inclui o automático)
    task.spawn(function()
        while alive do
            safe(afk.step)
            task.wait(0.3)
        end
    end)

    -- auto-trap: joga o trap no Rake quando ele chega perto (com cooldown)
    task.spawn(function()
        local last = 0
        while alive do
            if cfg.trap.auto then
                local _, rhrp = getRake()
                local ch      = lp.Character
                local chrp    = ch and ch:FindFirstChild("HumanoidRootPart")
                if rhrp and chrp and os.clock() - last >= cfg.trap.cooldown
                    and (rhrp.Position - chrp.Position).Magnitude <= cfg.trap.range then
                    last = os.clock()
                    safe(trapOnRake)
                end
            end
            task.wait(0.4)
        end
    end)

    -- relatório de capacidades do executor (o que NÃO existe aqui explica módulo que "não funciona")
    local function yn(v) return v and "ok" or "NÃO" end
    log("Executor: vim " .. yn(vim) .. " | firetouch " .. yn(fireTouch) .. " | fireprompt " .. yn(fireprompt)
        .. " | getconns " .. yn(getConns) .. " | hook " .. yn(hookmetamethod) .. " | getgc " .. yn(getgc))
end

env.VANTA_UNLOAD = unload
log("Suite carregada. Bolha V / RightShift = abrir/fechar. X ou Delete = descarregar tudo.")
-- FIM DO SCRIPT
