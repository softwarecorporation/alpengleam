#include <SDL3/SDL.h>
#include <SDL3_ttf/SDL_ttf.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// This screen only installs and retries. The Steam client owns Game Mode.
enum screen { INSTALL, DOWNLOADING, FAILED, RETRY, CLOSED };
enum { START_STEAM = 0, ERROR = 1, DESKTOP = 2 };
static SDL_Renderer *renderer;
static TTF_Font *regular, *bold;
static const SDL_FRect buttons[] = {{88, 452, 268, 68}, {372, 452, 228, 68}};
static const SDL_Color white = {247, 249, 252, 255}, mist = {192, 211, 224, 255};
static const SDL_Color ink = {12, 26, 40, 255}, sunrise = {255, 186, 135, 255};

static void fill(SDL_FRect box, SDL_Color c)
{
    SDL_SetRenderDrawColor(renderer, c.r, c.g, c.b, 255);
    SDL_RenderFillRect(renderer, &box);
}

static void text(TTF_Font *font, int size, SDL_Color color, SDL_FRect box, const char *str)
{
    TTF_SetFontSize(font, size);
    SDL_Surface *surface = TTF_RenderText_Blended_Wrapped(font, str, 0, color, 0);
    if (!surface) return;
    SDL_Texture *texture = SDL_CreateTextureFromSurface(renderer, surface);
    SDL_FRect dst = {box.x, box.y, surface->w, surface->h};
    if (box.w) dst.x += (box.w - dst.w) / 2;
    if (box.h) dst.y += (box.h - dst.h) / 2;
    SDL_RenderTexture(renderer, texture, NULL, &dst);
    SDL_DestroyTexture(texture);
    SDL_DestroySurface(surface);
}

static void peak(SDL_FPoint a, SDL_FPoint b, SDL_FPoint c, SDL_FColor color)
{
    SDL_Vertex vertices[] = {{a, color, {0, 0}}, {b, color, {0, 0}}, {c, color, {0, 0}}};
    SDL_RenderGeometry(renderer, NULL, vertices, 3, NULL, 0);
}

static void landscape(void)
{
    SDL_SetRenderDrawColor(renderer, ink.r, ink.g, ink.b, 255);
    SDL_RenderClear(renderer);
    // Keep the landscape to the right of the controls on the 1280 × 720 canvas.
    SDL_FColor blue = {0.14f, 0.29f, 0.39f, 1}, dusk = {0.09f, 0.20f, 0.29f, 1};
    SDL_FColor sunlit = {0.94f, 0.56f, 0.43f, 1}, shade = {0.07f, 0.15f, 0.22f, 1};
    for (int y = -80; y <= 80; y++) {
        float x = SDL_sqrtf(6400 - y * y);
        fill((SDL_FRect){1038 - x, 259 + y, 2 * x, 1}, sunrise);
    }
    peak((SDL_FPoint){672, 540}, (SDL_FPoint){929, 264}, (SDL_FPoint){1240, 540}, blue);
    peak((SDL_FPoint){810, 540}, (SDL_FPoint){1166, 204}, (SDL_FPoint){1470, 540}, dusk);
    peak((SDL_FPoint){937, 420}, (SDL_FPoint){1166, 204}, (SDL_FPoint){1091, 344}, sunlit);
    peak((SDL_FPoint){929, 264}, (SDL_FPoint){982, 366}, (SDL_FPoint){1069, 388}, sunlit);
    peak((SDL_FPoint){530, 630}, (SDL_FPoint){855, 386}, (SDL_FPoint){1440, 630}, dusk);
    peak((SDL_FPoint){742, 615}, (SDL_FPoint){1280, 336}, (SDL_FPoint){1280, 720}, blue);
    peak((SDL_FPoint){0, 720}, (SDL_FPoint){1280, 493}, (SDL_FPoint){1280, 720}, shade);
}

static void draw(enum screen screen, int focus, const char *progress)
{
    static const char *titles[] = {"Set up Steam", "Installing Steam", "Installation failed",
                                    "Steam couldn't start", "Steam closed"};
    static const char *actions[] = {"Install Steam", "Cancel", "Retry", "Retry", "Start Steam"};
    const char *body;
    switch (screen) {
    case INSTALL:
        body = "Install the Steam package from Flathub.\nValve's client will download its updates at launch.";
        break;
    case DOWNLOADING: body = progress; break;
    case FAILED: body = "Check your internet connection and free space.\nYou can retry or open Desktop to read the log."; break;
    case RETRY: body = "Try again or open Desktop to check your setup\nwith alpengleam --check steam."; break;
    default: body = "Return to Game Mode or open a Desktop shell.";
    }
    // Only crop the scenery. Keep the controls and pointer coordinates in view.
    SDL_SetRenderLogicalPresentation(renderer, 1280, 720, SDL_LOGICAL_PRESENTATION_OVERSCAN);
    landscape();
    SDL_SetRenderLogicalPresentation(renderer, 1280, 720, SDL_LOGICAL_PRESENTATION_LETTERBOX);
    text(bold, 24, white, (SDL_FRect){88, 58, 0, 0}, "Alpengleam");
    text(bold, 54, white, (SDL_FRect){86, 188, 0, 0}, titles[screen]);
    text(regular, 24, mist, (SDL_FRect){88, 278, 0, 0}, body);
    if (screen == INSTALL || screen == DOWNLOADING)
        text(regular, 21, sunrise, (SDL_FRect){88, 372, 0, 0}, getenv("ALPENGLEAM_LIVE")
            ? "Live session. Downloads disappear on restart."
            : "Steam will start automatically on your next boot.");
    for (int i = 0; i < (screen == DOWNLOADING ? 1 : 2); i++) {
        fill(buttons[i], focus == i ? sunrise : (SDL_Color){41, 63, 82, 255});
        text(bold, 23, focus == i ? ink : white, buttons[i], i ? "Desktop" : actions[screen]);
    }
    text(regular, 19, mist, (SDL_FRect){88, 636, 0, 0}, screen == DOWNLOADING
        ? "Esc / B   Cancel download" : "Enter / A   Select          Esc / B   Desktop");
    SDL_RenderPresent(renderer);
}

// Flatpak writes progress updates on stdout unless --noninteractive is set.
// Only the exit status decides whether the installation succeeded.
static bool read_progress(SDL_Process *process, char *progress, size_t size)
{
    char data[4096], next[96] = "";
    size_t n;
    while ((n = SDL_ReadIO(SDL_GetProcessOutput(process), data, sizeof(data) - 1))) {
        data[n] = 0;
        for (char *line = strtok(data, "\n"); line; line = strtok(NULL, "\n")) {
            int current, total;
            char *end = strchr(line, '%');
            if (!end || end - line < 3) continue;
            int percent = atoi(end - 3);
            if (sscanf(line, "%*s %d/%d", &current, &total) == 2)
                snprintf(next, sizeof(next), "Package %d of %d     %d%%", current, total, percent);
            else
                snprintf(next, sizeof(next), "Downloading from Flathub     %d%%", percent);
        }
    }
    if (!next[0] || !strcmp(progress, next)) return false;
    SDL_strlcpy(progress, next, size);
    return true;
}

static int run(enum screen screen)
{
    SDL_Process *process = NULL;
    int focus = 0;
    char progress[96] = "";
    bool redraw = true;
    Uint64 poll = 0;
    for (;;) {
        // Check the installer even when pointer or controller events never stop.
        if (process && SDL_GetTicks() >= poll) {
            poll = SDL_GetTicks() + 250;
            redraw |= read_progress(process, progress, sizeof(progress));
            int code;
            if (SDL_WaitProcess(process, false, &code)) {
                SDL_DestroyProcess(process);
                if (code == 0) return START_STEAM;
                process = NULL;
                screen = FAILED;
                redraw = true;
            }
        }
        if (redraw) draw(screen, focus, progress);
        redraw = false;
        SDL_Event event;
        if (!SDL_WaitEventTimeout(&event, process ? 250 : -1)) continue;
        int previous = focus;
        bool select = false, back = false;
        switch (event.type) {
        case SDL_EVENT_QUIT: back = true; break;
        case SDL_EVENT_WINDOW_EXPOSED:
        case SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED: redraw = true; break;
        case SDL_EVENT_GAMEPAD_ADDED: SDL_OpenGamepad(event.gdevice.which); break;
        case SDL_EVENT_GAMEPAD_REMOVED: SDL_CloseGamepad(SDL_GetGamepadFromID(event.gdevice.which)); break;
        case SDL_EVENT_GAMEPAD_BUTTON_DOWN:
            switch (event.gbutton.button) {
            case SDL_GAMEPAD_BUTTON_SOUTH: select = true; break;
            case SDL_GAMEPAD_BUTTON_EAST: back = true; break;
            case SDL_GAMEPAD_BUTTON_DPAD_LEFT: focus = 0; break;
            case SDL_GAMEPAD_BUTTON_DPAD_RIGHT: focus = 1; break;
            }
            break;
        case SDL_EVENT_KEY_DOWN:
            if (event.key.repeat) continue;
            switch (event.key.key) {
            case SDLK_ESCAPE: back = true; break;
            case SDLK_LEFT: case SDLK_UP: focus = 0; break;
            case SDLK_RIGHT: case SDLK_DOWN: focus = 1; break;
            case SDLK_TAB: focus ^= 1; break;
            case SDLK_RETURN: case SDLK_KP_ENTER: case SDLK_SPACE: select = true; break;
            }
            break;
        case SDL_EVENT_MOUSE_MOTION:
        case SDL_EVENT_MOUSE_BUTTON_UP: {
            SDL_ConvertEventToRenderCoordinates(renderer, &event);
            bool click = event.type == SDL_EVENT_MOUSE_BUTTON_UP;
            SDL_FPoint pt = click ? (SDL_FPoint){event.button.x, event.button.y}
                                  : (SDL_FPoint){event.motion.x, event.motion.y};
            for (int i = 0; i < (process ? 1 : 2); i++) {
                if (!SDL_PointInRectFloat(&pt, &buttons[i])) continue;
                focus = i;
                select = click && event.button.button == SDL_BUTTON_LEFT;
            }
            break;
        }
        default: continue;
        }
        if (process) {
            focus = 0;
            if (!select && !back) continue;
            SDL_KillProcess(process, false);
            for (int i = 0; i < 20 && !SDL_WaitProcess(process, false, NULL); i++) {
                read_progress(process, progress, sizeof(progress));
                SDL_Delay(25);
            }
            if (!SDL_WaitProcess(process, false, NULL)) {
                SDL_KillProcess(process, true);
                SDL_WaitProcess(process, true, NULL);
            }
            SDL_DestroyProcess(process);
            process = NULL;
            screen = INSTALL;
            redraw = true;
            continue;
        }
        redraw |= previous != focus;
        if (back || (select && focus == 1)) return DESKTOP;
        if (!select) continue;
        if (screen == CLOSED || screen == RETRY) return START_STEAM;
        const char *args[] = {"flatpak", "--user", "install", "-y", "--or-update",
                              "--from", "/usr/share/alpengleam/steam.flatpakref", NULL};
        process = SDL_CreateProcess(args, true);
        if (process) SDL_CloseIO(SDL_GetProcessInput(process));
        screen = process ? DOWNLOADING : FAILED;
        redraw = true;
        SDL_strlcpy(progress, "Connecting to Flathub...", sizeof(progress));
    }
}

int main(int argc, char **argv)
{
    if (argc != 2 || !getuid()) return ERROR;
    if (!strcmp(argv[1], "display")) {
        if (!SDL_Init(SDL_INIT_VIDEO)) goto error;
        const SDL_DisplayMode *mode = SDL_GetCurrentDisplayMode(SDL_GetPrimaryDisplay());
        if (!mode) goto error;
        int width = (int)SDL_roundf(mode->w * mode->pixel_density);
        int height = (int)SDL_roundf(mode->h * mode->pixel_density);
        SDL_Quit();
        if (width <= 0 || height <= 0) return ERROR;
        printf("%dx%d\n", width, height);
        return 0;
    }
    enum screen screen;
    if (!strcmp(argv[1], "install")) screen = INSTALL;
    else if (!strcmp(argv[1], "retry")) screen = RETRY;
    else if (!strcmp(argv[1], "closed")) screen = CLOSED;
    else return ERROR;

    if (!SDL_Init(SDL_INIT_VIDEO | SDL_INIT_GAMEPAD) || !TTF_Init()) goto error;
    SDL_Window *window = SDL_CreateWindow("Alpengleam", 1280, 720, SDL_WINDOW_FULLSCREEN);
    // Wayland needs a texture-backed window even on a software-rendered GPU.
    if (!window || !(renderer = SDL_CreateRenderer(window, NULL))) goto error;
    regular = TTF_OpenFont("/usr/share/fonts/dejavu/DejaVuSans.ttf", 24);
    bold = TTF_OpenFont("/usr/share/fonts/dejavu/DejaVuSans-Bold.ttf", 54);
    if (!regular || !bold) goto error;
    int choice = run(screen);
    TTF_CloseFont(bold);
    TTF_CloseFont(regular);
    TTF_Quit();
    SDL_DestroyRenderer(renderer);
    SDL_DestroyWindow(window);
    SDL_Quit();
    return choice;
error:
    fprintf(stderr, "Steam setup: %s\n", SDL_GetError());
    return ERROR;
}
