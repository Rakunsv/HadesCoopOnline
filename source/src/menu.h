// Hades co-op online. Licencia MIT.
// Un boton propio en el menu principal de Hades, y la version del mod en una esquina.
// Los tamanos y lugares son los de HadesMainMenuAPI, Copyright (c) Uladzislau Niakalayevich, licencia MIT,
// comprobados contra los dos motores del juego (Hades 1, DirectX y Vulkan).
#pragma once

#include <windows.h>

#include <cstdint>
#include <cstring>
#include <string>

namespace hco {

struct MenuPoint {
    float x, y;
};

struct MenuEngine {
    void *(**aligned_malloc)(size_t size, size_t alignment); // el juego libera con su _aligned_free
    void **MainMenu_vftable;
    void (*MainMenu_Update)(void *menu, float elapsed, void *input);
    void (*MainMenu_OnLanguageChanged)(void *menu);
    void *(*GetTopMenuScreen)(void *manager, bool);
    void (*Vector_push)(void *vector, void **value);
    void *(*Button_ctor)(void *button, void *menu);
    void (*Button_Load)(void *button, const void *data);
    void (*Button_SetLocation)(void *button, const MenuPoint *at);
    void (*Button_SetParent)(void *button, void *container);
    void (*Button_SetText)(void *button, const char *text);
    void (*Button_SetFont)(void *button, const void *name);
    void (*Button_SetTextColor)(void *button, uint32_t color);
    void *(*TextBox_ctor)(void *box, const MenuPoint *at);
    void (*TextBox_SetText)(void *box, const char *text);
    void (*TextBox_SetFont)(void *box, const void *name);
    void (*TextBox_SetTextColor)(void *box, uint32_t color);
    void (*Component_Load)(void *component, const void *data);
    void (*Component_SetLocation)(void *component, const MenuPoint *at);
    void (*Component_SetParent)(void *component, void *container);
};

class MainMenu {
  public:
    using Action = void (*)();

    // clicked: apretaron el boton. back: abrio la pantalla siguiente y volvio sin jugar.
    bool Install(const MenuEngine &engine, Action clicked, Action back) {
        engine_ = engine;
        clicked_ = clicked;
        back_ = back;
        instance_ = this;
        return Replace(reinterpret_cast<void *>(engine.MainMenu_Update), reinterpret_cast<void *>(&OnUpdate)) &&
               Replace(reinterpret_cast<void *>(engine.MainMenu_OnLanguageChanged), reinterpret_cast<void *>(&OnLanguage));
    }

    void SetTexts(const char *button, const char *corner) {
        buttonText_ = button;
        cornerText_ = corner;
    }

    // En cada cuadro del menu. true: acaba de crear el boton.
    bool Frame(void *menu) {
        if (opened_) {
            const bool top = engine_.GetTopMenuScreen(At<void *>(menu, kScreenManager), false) == menu;
            if (!top) {
                away_ = true;
            } else if (away_) {
                opened_ = away_ = false;
                back_();
            }
        }
        if (buttonText_.empty() || menu == failed_ || Has(menu, button_))
            return false;
        if (!Build(menu)) {
            failed_ = menu;
            return false;
        }
        return true;
    }

    void *Button() const { return button_; }
    void *Corner() const { return corner_; }

    static constexpr size_t kButtonSize = 0xA88, kTextBoxSize = 0xCE0;
    static constexpr size_t kLocation = 0x10, kFadeOpacity = 0x38, kFadeDelay = 0x3C, kFadeTarget = 0x40, kData = 0x88,
                            kOnActivated = 0x890;
    static constexpr size_t kScreenManager = 0x58, kContainer = 0x60, kComponents = 0x148;
    static constexpr size_t kPlayButton = 0x4D8, kExitButton = 0x4F8;
    static constexpr float kSpacing = 85;

    template <typename T> static T &At(void *base, size_t offset) {
        return *reinterpret_cast<T *>(static_cast<uint8_t *>(base) + offset);
    }

  private:
    struct Vector {
        void **begin, **end, **capacity;
    };
    struct Text { // eastl::string cuando no guarda las letras adentro: lo dice el bit mas alto
        const char *begin;
        uint64_t size, capacity;
        explicit Text(const char *s) : begin(s), size(std::strlen(s)), capacity(size | 1ull << 63) {}
    };
    struct Function { // eastl::function<void()>
        void *storage[2];
        void *(*manager)(void *, void *, int);
        void (*invoke)(const void *);
    };

    static bool Has(void *menu, void *component) {
        const Vector &all = At<Vector>(menu, kComponents);
        for (void **p = all.begin; component && p != all.end; ++p)
            if (*p == component)
                return true;
        return false;
    }

    // El que se agrega queda dibujado y elegido justo antes que "other".
    void Add(void *menu, void *component, void *other) {
        Vector &all = At<Vector>(menu, kComponents);
        engine_.Vector_push(&all, &component);
        for (void **p = all.end - 1; p != all.begin && *p != other; --p) {
            void *before = p[-1];
            p[-1] = p[0];
            p[0] = before;
            if (before == other)
                break;
        }
    }

    void Appear(void *component, float delay) {
        At<float>(component, kFadeOpacity) = 0;
        At<float>(component, kFadeTarget) = 1;
        At<float>(component, kFadeDelay) = delay;
    }

    bool Build(void *menu) {
        void *play = At<void *>(menu, kPlayButton), *exit = At<void *>(menu, kExitButton);
        if (!Has(menu, play) || !Has(menu, exit) || At<void *>(play, 0) != At<void *>(exit, 0))
            return false; // no es el menu que conozco
        void *container = static_cast<uint8_t *>(menu) + kContainer;

        void *button = (*engine_.aligned_malloc)(kButtonSize, 8);
        auto *action = static_cast<Function *>((*engine_.aligned_malloc)(sizeof(Function), 8));
        if (!button || !action)
            return false;
        engine_.Button_ctor(button, menu);
        if (At<void *>(button, 0) != At<void *>(exit, 0) || At<Vector>(button, kOnActivated).begin)
            return false;
        engine_.Button_Load(button, &At<uint8_t>(exit, kData));
        const MenuPoint at = At<MenuPoint>(exit, kLocation), below{at.x, at.y + kSpacing};
        engine_.Button_SetLocation(exit, &below);
        engine_.Button_SetLocation(button, &at);
        engine_.Button_SetParent(button, container);
        const Text font("Credits_AlegreyaSansSCExtraBold");
        engine_.Button_SetFont(button, &font);
        engine_.Button_SetTextColor(button, 0xFFCCCCCC);
        engine_.Button_SetText(button, buttonText_.c_str());
        Appear(button, 1.05f);
        *action = {{nullptr, nullptr}, [](void *, void *, int) -> void * { return nullptr; }, [](const void *) { instance_->Click(); }};
        At<Vector>(button, kOnActivated) = {reinterpret_cast<void **>(action), reinterpret_cast<void **>(action + 1),
                                            reinterpret_cast<void **>(action + 1)};
        Add(menu, button, exit);
        button_ = button;

        corner_ = nullptr;
        void *corner = !cornerText_.empty() ? (*engine_.aligned_malloc)(kTextBoxSize, 8) : nullptr;
        if (corner) {
            const MenuPoint place{120, 1036};
            engine_.TextBox_ctor(corner, &place);
            engine_.Component_Load(corner, &At<uint8_t>(exit, kData)); // el aspecto de "Salir", que siempre esta
            engine_.Component_SetLocation(corner, &place);
            engine_.Component_SetParent(corner, container);
            const Text small("AlegreyaSansSCMedium");
            engine_.TextBox_SetFont(corner, &small);
            engine_.TextBox_SetTextColor(corner, 0xFF777777);
            engine_.TextBox_SetText(corner, cornerText_.c_str());
            Appear(corner, 1.5f);
            Add(menu, corner, exit);
            corner_ = corner;
        }
        return true;
    }

    void Click() {
        opened_ = true;
        away_ = false;
        clicked_();
    }

    // Cambia una de las funciones del menu en su tabla.
    bool Replace(void *original, void *mine) {
        for (void **slot = engine_.MainMenu_vftable; slot != engine_.MainMenu_vftable + 26; ++slot) {
            if (*slot != original)
                continue;
            DWORD before;
            if (!VirtualProtect(slot, sizeof *slot, PAGE_READWRITE, &before))
                return false;
            *slot = mine;
            VirtualProtect(slot, sizeof *slot, before, &before);
            return true;
        }
        return false;
    }

    static void OnUpdate(void *menu, float elapsed, void *input) {
        instance_->engine_.MainMenu_Update(menu, elapsed, input);
        instance_->guard_(menu);
    }
    static void OnLanguage(void *menu) {
        MainMenu &self = *instance_;
        self.engine_.MainMenu_OnLanguageChanged(menu); // vuelve a poner los textos del juego
        if (Has(menu, self.button_)) {
            const Text font("Credits_AlegreyaSansSCExtraBold");
            self.engine_.Button_SetFont(self.button_, &font);
            self.engine_.Button_SetText(self.button_, self.buttonText_.c_str());
        }
        if (Has(menu, self.corner_))
            self.engine_.TextBox_SetText(self.corner_, self.cornerText_.c_str());
    }

    static inline MainMenu *instance_ = nullptr;
    MenuEngine engine_{};
    Action clicked_ = nullptr, back_ = nullptr;
    std::string buttonText_, cornerText_;
    void *button_ = nullptr, *corner_ = nullptr, *failed_ = nullptr;
    bool opened_ = false, away_ = false;

  public:
    // Lo que corre en cada cuadro del menu: main.cpp lo rodea con una proteccion.
    void (*guard_)(void *menu) = [](void *menu) { instance_->Frame(menu); };
};

} // namespace hco
