// Lo que se usa del menu principal (menu.h). Si falta algo, el mod funciona igual pero sin su boton ahi.
HCO_MENU(aligned_malloc, "__imp__aligned_malloc");
HCO_MENU(MainMenu_vftable, "??_7MainMenuScreen@sgg@@6BGameScreen@1@@");
HCO_MENU(MainMenu_Update, "sgg::MainMenuScreen::Update");
HCO_MENU(MainMenu_OnLanguageChanged, "sgg::MainMenuScreen::OnLanguageChanged");
HCO_MENU(GetTopMenuScreen, "sgg::ScreenManager::GetTopMenuScreen");
HCO_MENU(Vector_push,
         "eastl::stack<sgg::IUndoRedoRecord *,eastl::vector<sgg::IUndoRedoRecord *,eastl::allocator_forge> >::push");
HCO_MENU(Button_ctor, "sgg::GUIComponentButton::GUIComponentButton");
HCO_MENU(Button_Load, "sgg::GUIComponentButton::Load");
HCO_MENU(Button_SetLocation, "sgg::GUIComponentButton::SetLocation");
HCO_MENU(Button_SetParent, "sgg::GUIComponentButton::SetParent");
HCO_MENU(Button_SetText, "sgg::GUIComponentButton::SetText");
HCO_MENU(Button_SetFont, "sgg::GUIComponentButton::SetFont");
HCO_MENU(Button_SetTextColor, "sgg::GUIComponentButton::SetTextColor");
HCO_MENU(TextBox_ctor, "??0GUIComponentTextBox@sgg@@QEAA@AEBVVector2@Vectormath@@@Z");
HCO_MENU(TextBox_SetText, "sgg::GUIComponentTextBox::SetText");
HCO_MENU(TextBox_SetFont, "sgg::GUIComponentTextBox::SetFont");
HCO_MENU(TextBox_SetTextColor, "sgg::GUIComponentTextBox::SetTextColor");
HCO_MENU(Component_Load, "sgg::GUIComponent::Load");
HCO_MENU(Component_SetLocation, "sgg::GUIComponent::SetLocation");
HCO_MENU(Component_SetParent, "sgg::GUIComponent::SetParent");
