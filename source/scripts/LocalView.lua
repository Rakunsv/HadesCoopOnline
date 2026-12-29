-- Hades co-op online. Licencia MIT.
-- El mod base esta pensado para dos personas frente a la misma pantalla. Online cada uno
-- tiene la suya: solo su HUD, su camara y el zoom original del juego.
-- Se ejecuta antes de que TN_CoopMod instale sus cambios, asi que ya toma estas versiones.

local SecondPlayerUi = ModRequire "../TN_CoopMod/SecondPlayerUI.lua"
local CoopCamera = ModRequire "../TN_CoopMod/CoopCamera.lua"
local CoopControl = ModRequire "../TN_CoopMod/CoopControl.lua"
local CoopPlayers = ModRequire "../TN_CoopMod/CoopPlayers.lua"
local HeroContext = ModRequire "../TN_CoopMod/HeroContext.lua"
local CombinedTraitsUI = ModRequire "../TN_CoopMod/CombinedTraitsUI.lua"
local RunEx = ModRequire "../TN_CoopMod/RunEx.lua"
local OwnRun = ModRequire "OwnRun.lua"
local Friends = ModRequire "Friends.lua"

local function Nothing() end

-- Vida, municion, recarga y barra de llamada del aliado.
for name, value in pairs(SecondPlayerUi) do
    if type(value) == "function" then
        SecondPlayerUi[name] = Nothing
    end
end

-- Zoom original: el mod base aleja la camara para que entren los dos.
CoopCamera.CreateRoomWrapHook = function(baseFun, ...)
    return baseFun(...)
end

-- La camara sigue solo a tu personaje. Si moriste y estas mirando, sigue a uno de tus amigos (OwnRun.Watched).
CoopCamera.IgnoreHeroes = setmetatable({}, {
    __index = function(_, hero)
        local mine = CoopPlayers.GetHero(1)
        local followed = OwnRun.Spectating and not RunEx.IsRunEnded() and OwnRun.Watched() or mine
        return mine ~= nil and hero ~= followed
    end
})
CoopCamera.SetHeroIgnored = Nothing
CoopCamera.ResetIgnore = Nothing

-- La lista de bendiciones muestra siempre las tuyas.
CombinedTraitsUI.ChangeHeroInTraitsMenu = Nothing

-- El mod base reparte el teclado y los mandos entre dos personas, y para eso apaga el cambio automatico del
-- juego: quien tomaba el mando despues de entrar seguia viendo las teclas. Online hay una sola persona por
-- PC, asi que queda como en el juego original: vale lo que se este usando y los iconos cambian solos.
function CoopControl.InitControlSchemas()
    local _, schemas = GetTempRuntimeData("TN_Coop:control")
    CoopControl.Schemas.UserDefined = schemas or CoopControl.Schemas.Default
    CoopControl.Schemas.Current = CoopControl.Schemas.UserDefined
    SetConfigOption { Name = "AllowControlHotSwap", Value = true }
    CoopSetPlayerGamepad(2, -1) -- el personaje del amigo no usa ningun mando
end
for _, name in ipairs({ "SetPlayerControlSchema", "SwitchControlForMenu", "DisableMenuMode", "ResetAllPlayers", "Reset" }) do
    CoopControl[name] = Nothing
end

local LocalView = {}

local function IsAboutFriend()
    return Friends.NumberOf(HeroContext.GetCurrentHeroContext()) ~= nil
end

function LocalView.InitHooks()
    -- El mod base lo vuelve a apagar despues de algunos dialogos.
    local setConfigOption = SetConfigOption
    SetConfigOption = function(args)
        if args.Name == "AllowControlHotSwap" and not args.Value then
            return
        end
        return setConfigOption(args)
    end

    -- Lo que le pasa al aliado no debe hacer latir los numeros de tu HUD.
    local originalPulseText = PulseText
    PulseText = function(args)
        if not args.Id and args.ScreenAnchorReference and IsAboutFriend() then
            return
        end
        return originalPulseText(args)
    end
    -- Ni agregar o quitar iconos de tus bendiciones.
    for _, name in ipairs({ "TraitUIAdd", "TraitUIRemove", "TraitUIActivateTrait", "TraitUIDeactivateTrait",
        "TraitUIActivateTraits", "TraitUICreateComponent", "TraitUICreateText", "TraitUIUpdateText",
        "UpdateTraitNumber", "UpdateAdditionalTraitHint", "UpdateNumHiddenTraits" }) do
        local original = _G[name]
        if original then
            _G[name] = function(...)
                if IsAboutFriend() then
                    return
                end
                return original(...)
            end
        end
    end
end

return LocalView
