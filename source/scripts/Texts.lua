-- Hades co-op online. Licencia MIT.
-- Los textos que ve el jugador. En el codigo estan en español; con el juego en otro idioma salen en ingles.
-- Todo texto nuevo va con T("...") y su traduccion aqui: tests\test_nombres.ps1 avisa si falta alguna.

local ENGLISH = {
    -- Menu principal
    ["Online: con amigos"] = "Online: with friends",
    ["Online: fantasma"] = "Online: ghost test",
    ["Online: actualizar el mod"] = "Online: update the mod",
    ["Jugar online"] = "Play online",

    -- Conexion
    ["Mantén {AT}: menú online"] = "Hold {AT}: online menu",
    ["Un amigo"] = "A friend",
    ["Invitar a otro amigo"] = "Invite another friend",
    ["Invitar otra vez"] = "Invite again",
    ["Cancelar la invitación"] = "Cancel the invite",
    ["Salir de la sala"] = "Leave the lobby",
    ["Invitar a un amigo por Steam"] = "Invite a friend through Steam",
    ["Steam no disponible: abre Hades desde Steam"] = "Steam isn't available: open Hades from Steam",
    ["Esperando a tus amigos   F8 invitar   F9 cancelar   "] = "Waiting for your friends   F8 invite   F9 cancel   ",
    ["Conectando con %s   F9 salir"] = "Connecting to %s   F9 leave",
    ["   F8 invitar   "] = "   F8 invite   ",
    ["F8 invitar a un amigo   "] = "F8 invite a friend   ",
    ["El modo online se detuvo por un error. Reinicia Hades para volver a conectarte"]
        = "Online mode stopped because of an error. Restart Hades to reconnect",
    -- Los que manda la DLL (steam_net.h)
    ["Conectado"] = "Connected",
    ["Creando la sala"] = "Creating the lobby",
    ["Steam no respondio. Intenta de nuevo"] = "Steam didn't respond. Try again",
    ["Tu amigo entro a la sala"] = "Your friend joined the lobby",
    ["Tu amigo salio. Puedes invitarlo de nuevo"] = "Your friend left. You can invite them again",
    ["El anfitrion cerro la partida"] = "The host closed the game",
    ["Sin datos de tu amigo"] = "No data from your friend",
    ["No se pudo entrar: la sala esta llena o ya no existe"] = "Couldn't join: the lobby is full or no longer exists",
    ["Sala lista. Invita a tus amigos"] = "Lobby ready. Invite your friends",
    ["Tienen versiones distintas: actualicen todos el mod"] = "Your versions don't match: everyone needs to update the mod",
    ["Entraste a la sala"] = "You joined the lobby",
    ["Entrando a la sala"] = "Joining the lobby",

    -- Fantasma
    ["Fantasma"] = "Ghost",
    ["perfecta"] = "perfect",
    ["normal"] = "normal",
    ["mala"] = "bad",
    ["Prueba con fantasma, conexión %s   F7 cambiar conexión   "] = "Ghost test, %s connection   F7 change connection   ",

    -- Menu online
    ["Menú online"] = "Online menu",
    ["Tú"] = "You",
    ["Color"] = "Color",
    ["Intensidad"] = "Saturation",
    ["Brillo"] = "Brightness",
    ["Contorno"] = "Outline",
    ["Mi contorno"] = "My outline",
    ["Contorno de %s"] = "%s's outline",
    ["Contorno de mis amigos"] = "My friends' outlines",
    ["Efectos de %s"] = "%s's effects",
    ["Efectos de mis amigos"] = "My friends' effects",
    ["Mi dash de este color"] = "Dash in my color",
    ["Color automático"] = "Automatic color",
    ["Bendiciones de %s"] = "%s's boons",
    ["Bendiciones de tus amigos"] = "Your friends' boons",
    ["Termina la pelea para abrir el menú online"] = "Finish the fight to open the online menu",

    -- Bendiciones
    ["Bendiciones"] = "Boons",
    ["de %s"] = "%s's current build",
    ["nv. %d"] = "lv. %d",
    ["Nivel %d"] = "Level %d",
    ["%s todavía no tiene bendiciones."] = "%s has no boons yet.",

    -- Donde esta mi amigo
    [" (en pausa)"] = " (paused)",
    ["te espera en la salida para empezar"] = "is waiting at the exit to start",
    ["en pausa o cargando"] = "paused or loading",
    ["en la casa"] = "in the House",
    ["en una fuga"] = "in an escape attempt",
    ["murió: toma de la fuente y revive"] = "died: drink from the fountain to revive them",
    ["murió: revívelo con la bendición de un dios"] = "died: revive them with a god's boon",
    ["más adelante: tu próxima puerta te lleva ahí"] = "further ahead: your next door takes you there",
    ["viene más atrás"] = "is catching up",
    ["está en la tienda: se juntan en la próxima puerta"] = "is at the shop: you meet again at the next door",
    ["está en otra sala: se juntan en la próxima puerta"] = "is in another room: you meet again at the next door",
    ["te espera en la salida"] = "is waiting at the exit",

    -- Esperas
    ["Para seguir sin esperar, sal de la sala en el menú online"] = "To go on without waiting, leave the lobby in the online menu",
    ["Conectando con %s"] = "Connecting to %s",
    ["%s está en la casa: cuando salga viene a tu sala"] = "%s is in the House and will join your room after leaving",
    ["%s todavía no empezó su fuga"] = "%s hasn't started an escape yet",
    ["%s está peleando con Caronte"] = "%s is fighting Charon",
    ["%s viene más atrás"] = "%s is catching up",
    ["%s está en pausa o cargando"] = "%s is paused or loading",
    ["Esperando a que %s elija su puerta"] = "Waiting for %s to choose a door",
    ["Saliendo con %s"] = "Leaving with %s",
    ["Esperando a que %s salga contigo"] = "Waiting for %s to leave with you",
    ["Esperando a que %s llegue a la casa"] = "Waiting for %s to reach the House",
    ["Esperando a %s"] = "Waiting for %s",
    ["%s puso pausa"] = "%s paused",
    ["Cierra el menú para salir"] = "Close the menu to leave",
    ["Saliendo"] = "Leaving",

    -- Morir y revivir
    ["Revivir a %s"] = "Revive %s",
    ["en lugar de una mejora"] = "instead of a boon",
    ["%s te revivió"] = "%s revived you",
    ["Moriste. Esperando a %s"] = "You died. Waiting for %s",
    ["Moriste. Estás mirando a %s"] = "You died. Watching %s",
    ["Revives cuando tome de la fuente"] = "You'll revive when they drink from the fountain",
    ["Puede revivirte con la bendición de un dios, o con la fuente después del jefe"]
        = "They can revive you with a god's boon, or at the fountain after the boss",

    -- Trueque
    ["Trueque"] = "Trade",
    ["¿Con quién?"] = "Who with?",
    ["Ya la tienes, y esa no sube de nivel"] = "You already have it, and it can't level up",
    ["%s ya la tiene, y esa no sube de nivel"] = "%s already has it, and it can't level up",
    ["No sirve con tu arma"] = "Doesn't work with your weapon",
    ["No sirve con el arma de %s"] = "Doesn't work with %s's weapon",
    ["Ya tienes otra en ese lugar"] = "You already have one in that slot",
    ["%s ya tiene otra en ese lugar"] = "%s already has one in that slot",
    ["No se puede tener junto con otra tuya"] = "Can't be combined with one of yours",
    ["No se puede tener junto con otra de %s"] = "Can't be combined with one of %s's",
    ["Necesita otra mejora que no tienes"] = "Needs another boon you don't have",
    ["Necesita otra mejora que %s no tiene"] = "Needs another boon %s doesn't have",
    ["%d de oro"] = "%d gold",
    ["%d de vida"] = "%d health",
    ["%s y %s"] = "%s and %s",
    ["%d de %d"] = "%d of %d",
    ["¡Trueque hecho!"] = "Trade complete!",
    ["{G} Dar un regalo"] = "{G} Give a gift",
    ["Elige una bendición tuya, o ninguna"] = "Choose one of your boons, or none",
    ["Elige una suya, o ninguna"] = "Choose one of theirs, or none",
    ["Oro"] = "Gold",
    ["Vida"] = "Life", -- "Health" es el nombre de un texto del juego: lo cambiaria por el suyo, con un corazon
    ["Tu nivel sube a %d"] = "Yours goes up to level %d",
    ["Su nivel sube a %d"] = "Theirs goes up to level %d",
    ["Elige qué das o qué recibes"] = "Choose what you give or get",
    ["Regalar a %s"] = "Give to %s",
    ["Proponer a %s"] = "Offer to %s",
    ["la tiene llena"] = "theirs is full",
    ["la tienes llena"] = "yours is full",
    ["no alcanza"] = "not enough",
    ["No tienes bendiciones para dar"] = "You have no boons to give",
    ["%s no tiene bendiciones para dar"] = "%s has no boons to give",
    ["Elige qué das y qué recibes. Si no pides nada, es un regalo. Uno por persona en cada tienda."]
        = "Choose what you give and what you get. Ask for nothing to make it a gift. One per player in each shop.",
    ["Le das a %s"] = "You give %s",
    ["%s te da"] = "%s gives you",
    ["Retiraste el trueque"] = "You withdrew the trade",
    ["Rechazar"] = "Decline",
    ["%s quiere hacer un trueque contigo"] = "%s wants to trade with you",
    ["Mira la oferta, y ahí decides si la aceptas."] = "Look at the offer, then decide whether to accept it.",
    ["Ver la oferta"] = "See the offer",
    ["Un regalo"] = "A gift",
    ["La oferta de %s. Uno por persona en cada tienda."] = "%s's offer. One per player in each shop.",
    ["Y además %s"] = "Plus %s",
    ["Recibes"] = "You get",
    ["Nada"] = "Nothing",
    ["Das"] = "You give",
    ["Nada: es un regalo"] = "Nothing: it's a gift",
    ["Aceptar"] = "Accept",
    ["El trueque ya no se puede hacer"] = "The trade is no longer possible",
    ["%s ya hizo su trueque en esta tienda"] = "%s has already traded in this shop",
    ["%s no puede hacer ese trueque"] = "%s can't make that trade",
    ["%s no aceptó el trueque"] = "%s declined the trade",
    ["%s retiró el trueque"] = "%s withdrew the trade",
    ["{I} Retirar el trueque"] = "{I} Withdraw the trade",
    ["{I} Hacer un trueque"] = "{I} Trade",
    ["{I} Trueque con %s"] = "{I} Trade with %s",
    ["Esperando a que %s responda"] = "Waiting for %s to answer",
    ["Si está peleando, le aparece al terminar. Habla con Caronte para retirarlo"]
        = "If they're fighting, they'll see it afterwards. Talk to Charon to withdraw it",
    ["%s quiere hacer un trueque"] = "%s wants to trade",
    ["Lo ves al terminar la pelea"] = "You'll see it after the fight",
    ["Cierra el menú para verlo"] = "Close the menu to see it",
    ["Habla con Caronte para hacer un trueque"] = "Talk to Charon to trade",
}

local function InSpanish()
    -- Al abrir, el juego carga los mods dos veces: en la primera sus funciones todavia no existen.
    return GetLanguage ~= nil and GetLanguage({}) == "es"
end

-- T("Esperando a %s", nombre). Se pide cada vez: el idioma se puede cambiar con el juego abierto.
return function(text, ...)
    if not InSpanish() then
        text = ENGLISH[text] or text
    end
    return select("#", ...) > 0 and string.format(text, ...) or text
end
