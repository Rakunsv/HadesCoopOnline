// Funciones del juego que se usan. La DLL y la prueba de simbolos comparten esta lista.
HCO_RESOLVE(pushnumber, "lua_pushnumber");
HCO_RESOLVE(tonumberx, "lua_tonumberx");
HCO_RESOLVE(pushboolean, "lua_pushboolean");
HCO_RESOLVE(toboolean, "lua_toboolean");
HCO_RESOLVE(tolstring, "lua_tolstring");
HCO_RESOLVE(pushstring, "lua_pushstring");
HCO_RESOLVE(pushcclosure, "lua_pushcclosure");
HCO_RESOLVE(setglobal, "lua_setglobal");
HCO_RESOLVE(UnitManager_Get, "sgg::UnitManager::Get");
// Hay dos MoveInput; el nombre completo elige la que recibe un punto de destino.
HCO_RESOLVE(Unit_MoveInput, "?MoveInput@Unit@sgg@@QEAAXAEBVVector2@Vectormath@@M_NM@Z");
HCO_RESOLVE(PlayerUnit_StopMoving, "sgg::PlayerUnit::StopMoving");
HCO_RESOLVE(Unit_StopMoving, "sgg::Unit::StopMoving"); // para los enemigos: la de arriba es solo del jugador
HCO_RESOLVE(Unit_GetMaxSpeed, "sgg::Unit::GetMaxSpeed");
// Para el boton del menu principal.
HCO_OPTIONAL(getglobal, "lua_getglobal");
HCO_OPTIONAL(pcallk, "lua_pcallk");
HCO_OPTIONAL(settop, "lua_settop");
// Datos del juego. Si faltan, el mod funciona igual pero el juego se detiene al salir de la ventana.
HCO_OPTIONAL(requireFocus, "sgg::ConfigOptions::RequireFocusToUpdate");
HCO_OPTIONAL(window, "gWindow");
// Para el tercer y cuarto personaje (players.h). Son las mismas que usa HadesCoopMod para el segundo.
HCO_PLAYERS(Manager, "sgg::PlayerManager::Instance");
HCO_PLAYERS(NewPlayer, "sgg::Player::Player");
HCO_PLAYERS(GetUnitData, "sgg::GameDataManager::GetUnitData");
HCO_PLAYERS(CreateUnit, "sgg::UnitManager::CreatePlayerUnit");
HCO_PLAYERS(DeleteUnit, "sgg::Unit::Delete");
