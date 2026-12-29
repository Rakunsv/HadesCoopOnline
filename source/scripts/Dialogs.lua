-- Hades co-op online. Licencia MIT.
-- Al hacerle un regalo a alguien, el juego prueba sus dialogos uno por uno hasta que PlayTextLines le contesta que
-- alguno se vio. El mod base envuelve esa funcion, y otras que abren menus, y pierde la respuesta: se veian todos los
-- dialogos que tocaran, uno atras del otro, como si el regalo se hiciera varias veces. Aqui se devuelve.

local MenuHooks = ModRequire "../TN_CoopMod/hooks/MenuHooks.lua"

local Dialogs = {}

-- El mod base envuelve lo suyo despues que nosotros: por eso se cambia como lo envuelve, y no la funcion.
function Dialogs.Install()
    local hook = MenuHooks.HookUiControl
    function MenuHooks.HookUiControl(name)
        local original = _G[name]
        _G[name] = function(answer, ...)
            answer.Value = original(...)
        end
        hook(name)
        local wrapped = _G[name]
        _G[name] = function(...)
            local answer = {} -- uno por llamada: dentro del dialogo puede haber otro
            wrapped(answer, ...)
            return answer.Value
        end
    end
end

return Dialogs
