#include "my_application.h"

#include <dlfcn.h>
#include <epoxy/egl.h>
#include <epoxy/gl.h>
#include <flutter_linux/flutter_linux.h>
#include <gdk/gdkkeysyms.h>
#include <sys/stat.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

#ifdef GDK_WINDOWING_X11
#include <epoxy/glx.h>
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct RunnerWindow {
  MyApplication* app;
  GtkWindow* window;
  FlView* view;
  FlMethodChannel* channel;
  GtkGesture* press_gesture;
  GtkEventController* motion_controller;
  std::string kind;
  int64_t view_id;
  gdouble last_x_root;
  gdouble last_y_root;
  guint32 last_event_time;
  GWeakRef last_device;
  gboolean maximized;
  gboolean ask_close;
  gboolean app_close;
  gboolean fixed_size;
  gboolean lock_width;
  gboolean is_main;
  gboolean composited;
  int last_edge;
  int last_shape_w;
  int last_shape_h;
  gboolean last_shape_max;
  gint last_w;
  gint last_h;
  gint min_w;
  gint min_h;
  gboolean accept_files;
  gulong drag_signal_id;
  gint last_cfg_x;
  gint last_cfg_y;
  gint last_cfg_w;
  gint last_cfg_h;
  gboolean have_cfg;
  gint64 suppress_moved_until_us;
  guint moved_timer_id;
  guint focus_check_idle_id;
};

struct TrayItem {
  std::string id;
  std::string label;
  bool checked;
};

using AppIndicatorNewWithPathFn = gpointer (*)(const gchar* id,
                                               const gchar* icon_name,
                                               int category,
                                               const gchar* icon_theme_path);
using AppIndicatorSetStatusFn = void (*)(gpointer indicator, int status);
using AppIndicatorSetMenuFn = void (*)(gpointer indicator, GtkMenu* menu);
using AppIndicatorSetTitleFn = void (*)(gpointer indicator, const gchar* title);

struct PopupSlot;

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  RunnerWindow* main_win;
  std::vector<RunnerWindow*>* views;
  int multi_window_ok;  // -1 unknown, 0 unsupported (GL < 3.0), 1 supported
  FlMethodChannel* popup_channel;
  PopupSlot* popups[2];
  GtkStatusIcon* tray_icon;
  void* indicator_lib;
  gpointer indicator;
  AppIndicatorSetStatusFn indicator_set_status;
  AppIndicatorSetMenuFn indicator_set_menu;
  GtkWidget* tray_menu;
  std::vector<TrayItem>* tray_items;
  gboolean start_hidden;
  gboolean exit_requested;
  guint exit_fallback_timer_id;
  GtkNativeDialog* active_file_dialog;
  GtkWindow* active_file_dialog_owner;
  FlMethodCall* active_file_dialog_call;
  gulong active_file_dialog_handler_id;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static FlValue* lookup_arg(FlValue* map, const char* key) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  return fl_value_lookup_string(map, key);
}

static gboolean read_double(FlValue* map, const char* key, double* out) {
  FlValue* val = lookup_arg(map, key);
  if (val == nullptr) {
    return FALSE;
  }
  FlValueType type = fl_value_get_type(val);
  if (type == FL_VALUE_TYPE_FLOAT) {
    *out = fl_value_get_float(val);
    return TRUE;
  }
  if (type == FL_VALUE_TYPE_INT) {
    *out = static_cast<double>(fl_value_get_int(val));
    return TRUE;
  }
  return FALSE;
}

static gboolean read_int(FlValue* map, const char* key, int64_t* out) {
  FlValue* val = lookup_arg(map, key);
  if (val == nullptr || fl_value_get_type(val) != FL_VALUE_TYPE_INT) {
    return FALSE;
  }
  *out = fl_value_get_int(val);
  return TRUE;
}

static gboolean read_bool(FlValue* map, const char* key, gboolean* out) {
  FlValue* val = lookup_arg(map, key);
  if (val == nullptr || fl_value_get_type(val) != FL_VALUE_TYPE_BOOL) {
    return FALSE;
  }
  *out = fl_value_get_bool(val);
  return TRUE;
}

static const gchar* read_string(FlValue* map, const char* key) {
  FlValue* val = lookup_arg(map, key);
  if (val == nullptr || fl_value_get_type(val) != FL_VALUE_TYPE_STRING) {
    return nullptr;
  }
  return fl_value_get_string(val);
}

static std::string truncate_utf8(const gchar* s, size_t max_bytes) {
  if (s == nullptr) {
    return std::string();
  }
  size_t len = 0;
  while (len <= max_bytes && s[len] != '\0') {
    ++len;
  }
  if (len <= max_bytes) {
    return std::string(s, len);
  }
  size_t cut = max_bytes;
  while (cut > 0 && (static_cast<unsigned char>(s[cut]) & 0xC0) == 0x80) {
    --cut;
  }
  return std::string(s, cut);
}

static std::string sanitize_title_utf8(const gchar* s) {
  std::string t = truncate_utf8(s, 160);
  if (t.empty() || !g_utf8_validate(t.c_str(), static_cast<gssize>(t.size()), nullptr)) {
    return std::string();
  }
  std::string out;
  out.reserve(t.size());
  for (char ch : t) {
    const unsigned char u = static_cast<unsigned char>(ch);
    if (u >= 0x20 && u != 0x7F) {
      out.push_back(ch);
    }
  }
  return out;
}

static gboolean env_is_one(const char* name) {
  const char* val = g_getenv(name);
  return val != nullptr && strcmp(val, "1") == 0;
}

static gboolean env_is_zero(const char* name) {
  const char* val = g_getenv(name);
  return val != nullptr && strcmp(val, "0") == 0;
}

// Forward declarations for pooled native popups ("rehlsw/popup").
static bool has_active_popup(MyApplication* app);
static bool has_active_focusable_popup(MyApplication* app);
static bool is_any_active_popup_window_active(MyApplication* app);
static void dismiss_all_popups(MyApplication* app, const char* reason);
static void dismiss_popups_for_owner(MyApplication* app, GtkWindow* owner,
                                     const char* reason);
static void teardown_popups(MyApplication* app);
static void setup_popup_channel(MyApplication* app, FlEngine* engine);
static void cancel_exit_fallback_timer(MyApplication* app);
static void cancel_active_file_dialog(MyApplication* app);
static void quit_application_now(MyApplication* app);
static bool request_clean_exit(MyApplication* app);

static bool is_window_maximized(RunnerWindow* rw) {
  if (rw->window == nullptr) {
    return false;
  }
  GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(rw->window));
  if (gdk_win != nullptr) {
    return (gdk_window_get_state(gdk_win) & GDK_WINDOW_STATE_MAXIMIZED) != 0;
  }
  return rw->maximized != FALSE;
}

#ifndef EGL_PLATFORM_SURFACELESS_MESA
#define EGL_PLATFORM_SURFACELESS_MESA 0x31DD
#endif
#ifndef GLX_RENDERER_OPENGL_CORE_PROFILE_VERSION_MESA
#define GLX_RENDERER_OPENGL_CORE_PROFILE_VERSION_MESA 0x818A
#endif
#ifndef GLX_RENDERER_OPENGL_COMPATIBILITY_PROFILE_VERSION_MESA
#define GLX_RENDERER_OPENGL_COMPATIBILITY_PROFILE_VERSION_MESA 0x818B
#endif
#ifndef GLX_RENDERER_OPENGL_ES2_PROFILE_VERSION_MESA
#define GLX_RENDERER_OPENGL_ES2_PROFILE_VERSION_MESA 0x818D
#endif

#ifdef GDK_WINDOWING_X11
// Pure metadata query via GLX_MESA_query_renderer: determines GL/GLES version
// without loading libEGL, opening a second DRM screen, or creating any GL/EGL
// context or pbuffer (which caused full-screen black flicker on Intel 965GM SNA).
static bool query_x11_mesa_gl_ok(bool* out_ok) {
  GdkDisplay* gdk_dpy = gdk_display_get_default();
  if (gdk_dpy == nullptr || !GDK_IS_X11_DISPLAY(gdk_dpy)) {
    return false;
  }
  Display* xdpy = gdk_x11_display_get_xdisplay(gdk_dpy);
  if (xdpy == nullptr) {
    return false;
  }
  const int xscr = DefaultScreen(xdpy);
  if (!epoxy_has_glx_extension(xdpy, xscr, "GLX_MESA_query_renderer")) {
    return false;
  }
  using GlxQueryRendererIntFn =
      Bool (*)(Display*, int, int, unsigned int, unsigned int*);
  auto query_int = reinterpret_cast<GlxQueryRendererIntFn>(
      glXGetProcAddressARB(
          reinterpret_cast<const GLubyte*>("glXQueryRendererIntegerMESA")));
  if (query_int == nullptr) {
    return false;
  }
  unsigned int es_ver[3] = {0, 0, 0};
  unsigned int core_ver[3] = {0, 0, 0};
  unsigned int compat_ver[3] = {0, 0, 0};
  const bool have_es =
      query_int(xdpy, xscr, 0, GLX_RENDERER_OPENGL_ES2_PROFILE_VERSION_MESA,
                es_ver) != 0;
  const bool have_core =
      query_int(xdpy, xscr, 0, GLX_RENDERER_OPENGL_CORE_PROFILE_VERSION_MESA,
                core_ver) != 0;
  const bool have_compat =
      query_int(xdpy, xscr, 0,
                GLX_RENDERER_OPENGL_COMPATIBILITY_PROFILE_VERSION_MESA,
                compat_ver) != 0;
  if (!have_es && !have_core && !have_compat) {
    return false;
  }
  *out_ok = (have_es && es_ver[0] >= 3) || (have_core && core_ver[0] >= 3) ||
            (have_compat && compat_ver[0] >= 3);
  return true;
}
#endif

static bool can_create_secondary_gl_view(MyApplication* app) {
  if (app->multi_window_ok >= 0) {
    return app->multi_window_ok == 1;
  }
  const char* override_env = g_getenv("REHLSW_MULTIWINDOW");
  if (override_env != nullptr) {
    if (strcmp(override_env, "1") == 0) {
      app->multi_window_ok = 1;
      return true;
    }
    if (strcmp(override_env, "0") == 0) {
      app->multi_window_ok = 0;
      return false;
    }
  }
#ifdef GDK_WINDOWING_X11
  bool x11_ok = false;
  if (query_x11_mesa_gl_ok(&x11_ok)) {
    app->multi_window_ok = x11_ok ? 1 : 0;
    return x11_ok;
  }
#endif
  bool ok = false;
  EGLDisplay dpy = EGL_NO_DISPLAY;
  if (epoxy_has_egl_extension(EGL_NO_DISPLAY, "EGL_MESA_platform_surfaceless")) {
    auto get_platform_display_ext =
        reinterpret_cast<PFNEGLGETPLATFORMDISPLAYEXTPROC>(
            eglGetProcAddress("eglGetPlatformDisplayEXT"));
    if (get_platform_display_ext != nullptr) {
      dpy = get_platform_display_ext(EGL_PLATFORM_SURFACELESS_MESA,
                                     EGL_DEFAULT_DISPLAY, nullptr);
    }
  }
  if (dpy == EGL_NO_DISPLAY || !eglInitialize(dpy, nullptr, nullptr)) {
    dpy = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    if (dpy != EGL_NO_DISPLAY && !eglInitialize(dpy, nullptr, nullptr)) {
      dpy = EGL_NO_DISPLAY;
    }
  }
  if (dpy != EGL_NO_DISPLAY) {
    EGLenum prev_api = eglQueryAPI();
    eglBindAPI(EGL_OPENGL_ES_API);
    // EGL_PLATFORM_SURFACELESS_MESA exposes pbuffer configs only (not EGL_WINDOW_BIT,
    // which is eglChooseConfig's default EGL_SURFACE_TYPE). Try pbuffer configs first,
    // then default configs, then EGL_KHR_no_config_context.
    const EGLint pbuf_cfg_attrs[] = {
        EGL_SURFACE_TYPE, EGL_PBUFFER_BIT,
        EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
        EGL_NONE,
    };
    const EGLint any_cfg_attrs[] = {
        EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
        EGL_NONE,
    };
    EGLConfig cfg = nullptr;
    EGLint n = 0;
    bool have_cfg =
        (eglChooseConfig(dpy, pbuf_cfg_attrs, &cfg, 1, &n) && n > 0) ||
        (eglChooseConfig(dpy, any_cfg_attrs, &cfg, 1, &n) && n > 0);
    if (!have_cfg &&
        epoxy_has_egl_extension(dpy, "EGL_KHR_no_config_context")) {
      cfg = nullptr;
      have_cfg = true;
    }
    if (have_cfg) {
      // Strictly require OpenGL ES 3.0+ for secondary FlView + Impeller.
      // If ES 3 context creation fails, skip ES 2 / pbuffer / eglMakeCurrent.
      const EGLint ctx3_attrs[] = {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE};
      EGLContext ctx = eglCreateContext(dpy, cfg, EGL_NO_CONTEXT, ctx3_attrs);
      if (ctx != EGL_NO_CONTEXT) {
        EGLDisplay prev_dpy = eglGetCurrentDisplay();
        EGLSurface prev_draw = eglGetCurrentSurface(EGL_DRAW);
        EGLSurface prev_read = eglGetCurrentSurface(EGL_READ);
        EGLContext prev_ctx = eglGetCurrentContext();
        EGLSurface surf = EGL_NO_SURFACE;
        // Prefer surfaceless makeCurrent; only create a 1x1 pbuffer if required.
        gboolean made = eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, ctx);
        if (!made && cfg != nullptr) {
          const EGLint pbuf_attrs[] = {EGL_WIDTH, 1, EGL_HEIGHT, 1, EGL_NONE};
          surf = eglCreatePbufferSurface(dpy, cfg, pbuf_attrs);
          if (surf != EGL_NO_SURFACE) {
            made = eglMakeCurrent(dpy, surf, surf, ctx);
          }
        }
        if (made) {
          ok = epoxy_gl_version() >= 30;
          if (prev_dpy != EGL_NO_DISPLAY && prev_ctx != EGL_NO_CONTEXT) {
            eglMakeCurrent(prev_dpy, prev_draw, prev_read, prev_ctx);
          } else {
            eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
          }
        }
        if (surf != EGL_NO_SURFACE) {
          eglDestroySurface(dpy, surf);
        }
        eglDestroyContext(dpy, ctx);
      }
    }
    if (prev_api != EGL_NONE) {
      eglBindAPI(prev_api);
    }
  }
  app->multi_window_ok = ok ? 1 : 0;
  return ok;
}

static bool resize_edge_at(GtkWidget* widget, double x, double y,
                           gboolean lock_width, GdkWindowEdge* edge,
                           const char** cursor_name) {
  const int w = gtk_widget_get_allocated_width(widget);
  const int h = gtk_widget_get_allocated_height(widget);
  constexpr double kGrip = 8.0;
  const bool left = !lock_width && x < kGrip;
  const bool right = !lock_width && x >= w - kGrip;
  const bool top = y < kGrip;
  const bool bottom = y >= h - kGrip;
  if (!left && !right && !top && !bottom) {
    return false;
  }
  if (top && left) {
    *edge = GDK_WINDOW_EDGE_NORTH_WEST;
    *cursor_name = "nw-resize";
  } else if (top && right) {
    *edge = GDK_WINDOW_EDGE_NORTH_EAST;
    *cursor_name = "ne-resize";
  } else if (bottom && left) {
    *edge = GDK_WINDOW_EDGE_SOUTH_WEST;
    *cursor_name = "sw-resize";
  } else if (bottom && right) {
    *edge = GDK_WINDOW_EDGE_SOUTH_EAST;
    *cursor_name = "se-resize";
  } else if (top) {
    *edge = GDK_WINDOW_EDGE_NORTH;
    *cursor_name = "n-resize";
  } else if (bottom) {
    *edge = GDK_WINDOW_EDGE_SOUTH;
    *cursor_name = "s-resize";
  } else if (left) {
    *edge = GDK_WINDOW_EDGE_WEST;
    *cursor_name = "w-resize";
  } else {
    *edge = GDK_WINDOW_EDGE_EAST;
    *cursor_name = "e-resize";
  }
  return true;
}

static void clear_runner_window_refs(RunnerWindow* rw) {
  if (rw->moved_timer_id != 0) {
    g_source_remove(rw->moved_timer_id);
    rw->moved_timer_id = 0;
  }
  if (rw->focus_check_idle_id != 0) {
    g_source_remove(rw->focus_check_idle_id);
    rw->focus_check_idle_id = 0;
  }
  if (rw->channel != nullptr) {
    fl_method_channel_set_method_call_handler(rw->channel, nullptr, nullptr,
                                              nullptr);
    g_clear_object(&rw->channel);
  }
  if (rw->press_gesture != nullptr) {
    g_signal_handlers_disconnect_by_data(rw->press_gesture, rw);
    g_clear_object(&rw->press_gesture);
  }
  if (rw->motion_controller != nullptr) {
    g_signal_handlers_disconnect_by_data(rw->motion_controller, rw);
    g_clear_object(&rw->motion_controller);
  }
  g_weak_ref_clear(&rw->last_device);
}

static void set_window_min_size(GtkWindow* window, gint min_w, gint min_h,
                                gboolean lock_width = FALSE) {
  GdkDisplay* display = gdk_display_get_default();
  if (display != nullptr) {
    GdkMonitor* mon = gdk_display_get_primary_monitor(display);
    if (mon == nullptr) {
      mon = gdk_display_get_monitor(display, 0);
    }
    if (mon != nullptr) {
      GdkRectangle area{};
      gdk_monitor_get_workarea(mon, &area);
      if (area.width > 0 && area.height > 0) {
        min_w = std::min(area.width, std::min(min_w, std::max(320, area.width - 80)));
        min_h = std::min(area.height, std::min(min_h, std::max(240, area.height - 80)));
      }
    }
  }
  GdkGeometry geom{};
  geom.min_width = min_w;
  geom.min_height = min_h;
  GdkWindowHints hints = GDK_HINT_MIN_SIZE;
  if (lock_width) {
    geom.max_width = min_w;
    geom.max_height = 16384;
    hints = static_cast<GdkWindowHints>(GDK_HINT_MIN_SIZE | GDK_HINT_MAX_SIZE);
  }
  gtk_window_set_geometry_hints(window, nullptr, &geom, hints);
}

static void reset_resize_cursor(RunnerWindow* rw) {
  if (rw == nullptr || rw->last_edge < 0) {
    return;
  }
  rw->last_edge = -1;
  if (rw->window != nullptr) {
    GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(rw->window));
    if (gdk_win != nullptr) {
      gdk_window_set_cursor(gdk_win, nullptr);
    }
  }
}

static void window_press_cb(GtkGestureMultiPress* gesture, gint n_press,
                            gdouble x, gdouble y, gpointer user_data) {
  auto* rw = static_cast<RunnerWindow*>(user_data);
  GdkEvent* ev = gtk_get_current_event();
  GdkDevice* device = nullptr;
  const bool have_press = (ev != nullptr && ev->type == GDK_BUTTON_PRESS);
  if (have_press) {
    rw->last_x_root = ev->button.x_root;
    rw->last_y_root = ev->button.y_root;
    rw->last_event_time = ev->button.time;
    device = ev->button.device;
    g_weak_ref_set(&rw->last_device, device);
  } else {
    rw->last_event_time = GDK_CURRENT_TIME;
  }
  if (have_press && rw->app != nullptr && has_active_popup(rw->app)) {
    dismiss_all_popups(rw->app, "outside");
  }
  if (have_press && n_press == 1 && rw->window != nullptr &&
      !is_window_maximized(rw) && !rw->fixed_size) {
    GdkWindowEdge edge = GDK_WINDOW_EDGE_SOUTH_EAST;
    const char* cursor_name = nullptr;
    if (resize_edge_at(GTK_WIDGET(rw->window), x, y, rw->lock_width, &edge,
                       &cursor_name)) {
      gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
      GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(rw->window));
      if (gdk_win != nullptr && device != nullptr) {
        gdk_window_begin_resize_drag_for_device(
            gdk_win, edge, device, 1,
            static_cast<gint>(std::lround(rw->last_x_root)),
            static_cast<gint>(std::lround(rw->last_y_root)),
            rw->last_event_time);
      } else {
        gtk_window_begin_resize_drag(
            rw->window, edge, 1,
            static_cast<gint>(std::lround(rw->last_x_root)),
            static_cast<gint>(std::lround(rw->last_y_root)),
            rw->last_event_time);
      }
      gtk_event_controller_reset(GTK_EVENT_CONTROLLER(gesture));
    }
  }
  if (ev != nullptr) {
    gdk_event_free(ev);
  }
}

static void window_motion_cb(GtkEventControllerMotion* /*controller*/,
                             gdouble x, gdouble y, gpointer user_data) {
  auto* rw = static_cast<RunnerWindow*>(user_data);
  if (rw->window == nullptr) {
    return;
  }
  GdkWindowEdge edge = GDK_WINDOW_EDGE_SOUTH_EAST;
  const char* cursor_name = nullptr;
  int next_edge = -1;
  if (!rw->fixed_size && !is_window_maximized(rw)) {
    GtkWidget* widget = GTK_WIDGET(rw->window);
    if (resize_edge_at(widget, x, y, rw->lock_width, &edge, &cursor_name)) {
      next_edge = static_cast<int>(edge);
    }
  }
  if (next_edge == rw->last_edge) {
    return;
  }
  GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(rw->window));
  if (gdk_win == nullptr) {
    return;
  }
  rw->last_edge = next_edge;
  if (next_edge >= 0 && cursor_name != nullptr) {
    GdkCursor* cursor = gdk_cursor_new_from_name(
        gdk_window_get_display(gdk_win), cursor_name);
    gdk_window_set_cursor(gdk_win, cursor);
    if (cursor != nullptr) {
      g_object_unref(cursor);
    }
  } else {
    gdk_window_set_cursor(gdk_win, nullptr);
  }
}

static void window_motion_leave_cb(GtkEventControllerMotion* /*controller*/,
                                   gpointer user_data) {
  reset_resize_cursor(static_cast<RunnerWindow*>(user_data));
}

static void update_rounded_shape(RunnerWindow* rw) {
  if (rw == nullptr || rw->window == nullptr || rw->composited) {
    return;
  }
  GtkWidget* widget = GTK_WIDGET(rw->window);
  GdkWindow* gdk_win = gtk_widget_get_window(widget);
  if (gdk_win == nullptr) {
    return;
  }
  const int w = gtk_widget_get_allocated_width(widget);
  const int h = gtk_widget_get_allocated_height(widget);
  if (w <= 0 || h <= 0) {
    return;
  }
  if (w == rw->last_shape_w && h == rw->last_shape_h &&
      rw->maximized == rw->last_shape_max) {
    return;
  }
  rw->last_shape_w = w;
  rw->last_shape_h = h;
  rw->last_shape_max = rw->maximized;
  if (rw->maximized) {
    gdk_window_shape_combine_region(gdk_win, nullptr, 0, 0);
    return;
  }
  constexpr int kRadius = 10;
  cairo_region_t* region = cairo_region_create();
  cairo_rectangle_int_t mid = {0, kRadius, w, std::max(0, h - 2 * kRadius)};
  if (mid.height > 0) {
    cairo_region_union_rectangle(region, &mid);
  }
  for (int i = 0; i < kRadius; ++i) {
    const double dy = (kRadius - 0.5) - i;
    const int inset = std::max(
        0, kRadius - static_cast<int>(std::lround(std::sqrt(
                         std::max(0.0, static_cast<double>(kRadius * kRadius) -
                                           dy * dy)))));
    const int span = std::max(0, w - 2 * inset);
    if (span > 0) {
      cairo_rectangle_int_t top_row = {inset, i, span, 1};
      cairo_rectangle_int_t bot_row = {inset, h - 1 - i, span, 1};
      cairo_region_union_rectangle(region, &top_row);
      cairo_region_union_rectangle(region, &bot_row);
    }
  }
  gdk_window_shape_combine_region(gdk_win, region, 0, 0);
  cairo_region_destroy(region);
}

static void window_size_allocate_cb(GtkWidget* /*widget*/,
                                    GtkAllocation* /*allocation*/,
                                    gpointer user_data) {
  update_rounded_shape(static_cast<RunnerWindow*>(user_data));
}

static bool is_x11_window(GtkWindow* window) {
#ifdef GDK_WINDOWING_X11
  if (window == nullptr) {
    return false;
  }
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  return display != nullptr && GDK_IS_X11_DISPLAY(display);
#else
  (void)window;
  return false;
#endif
}

static gboolean window_moved_debounce_cb(gpointer user_data) {
  auto* rw = static_cast<RunnerWindow*>(user_data);
  rw->moved_timer_id = 0;
  if (rw->window == nullptr || rw->channel == nullptr ||
      is_window_maximized(rw)) {
    return G_SOURCE_REMOVE;
  }
  gint x = 0;
  gint y = 0;
  gint w = 0;
  gint h = 0;
  gtk_window_get_position(rw->window, &x, &y);
  gtk_window_get_size(rw->window, &w, &h);
  if (w <= 0 || h <= 0) {
    return G_SOURCE_REMOVE;
  }
  const bool x11 = is_x11_window(rw->window);
  const bool pos_changed = x11 && (x != rw->last_cfg_x || y != rw->last_cfg_y);
  const bool size_changed = (w != rw->last_cfg_w || h != rw->last_cfg_h);
  if (!pos_changed && !size_changed) {
    return G_SOURCE_REMOVE;
  }
  rw->last_cfg_x = x;
  rw->last_cfg_y = y;
  rw->last_cfg_w = w;
  rw->last_cfg_h = h;
  rw->last_w = w;
  rw->last_h = h;

  g_autoptr(FlValue) map = fl_value_new_map();
  if (x11) {
    fl_value_set_string_take(map, "x",
                             fl_value_new_float(static_cast<double>(x)));
    fl_value_set_string_take(map, "y",
                             fl_value_new_float(static_cast<double>(y)));
  }
  fl_value_set_string_take(map, "width",
                           fl_value_new_float(static_cast<double>(w)));
  fl_value_set_string_take(map, "height",
                           fl_value_new_float(static_cast<double>(h)));
  fl_method_channel_invoke_method(rw->channel, "moved", map, nullptr, nullptr,
                                  nullptr);
  return G_SOURCE_REMOVE;
}

static gboolean window_configure_cb(GtkWidget* /*widget*/,
                                    GdkEventConfigure* event,
                                    gpointer user_data) {
  auto* rw = static_cast<RunnerWindow*>(user_data);
  if (rw == nullptr || rw->window == nullptr || event == nullptr ||
      event->width <= 0 || event->height <= 0 || is_window_maximized(rw)) {
    return FALSE;
  }
  rw->last_w = event->width;
  rw->last_h = event->height;
  if (!rw->have_cfg || g_get_monotonic_time() < rw->suppress_moved_until_us) {
    rw->last_cfg_x = event->x;
    rw->last_cfg_y = event->y;
    rw->last_cfg_w = event->width;
    rw->last_cfg_h = event->height;
    rw->have_cfg = TRUE;
    return FALSE;
  }
  const bool x11 = is_x11_window(rw->window);
  const bool pos_changed =
      x11 && (event->x != rw->last_cfg_x || event->y != rw->last_cfg_y);
  const bool size_changed =
      (event->width != rw->last_cfg_w || event->height != rw->last_cfg_h);
  if (!pos_changed && !size_changed) {
    return FALSE;
  }
  if (rw->app != nullptr) {
    dismiss_popups_for_owner(rw->app, rw->window, "move");
  }
  if (rw->moved_timer_id != 0) {
    g_source_remove(rw->moved_timer_id);
  }
  rw->moved_timer_id = g_timeout_add(180, window_moved_debounce_cb, rw);
  return FALSE;
}

static void window_drag_data_received_cb(GtkWidget* /*widget*/,
                                         GdkDragContext* context,
                                         gint /*x*/,
                                         gint /*y*/,
                                         GtkSelectionData* selection_data,
                                         guint /*info*/,
                                         guint time,
                                         gpointer user_data) {
  auto* rw = static_cast<RunnerWindow*>(user_data);
  if (rw == nullptr || !rw->accept_files || rw->channel == nullptr ||
      selection_data == nullptr) {
    gtk_drag_finish(context, FALSE, FALSE, time);
    return;
  }
  gchar** uris = gtk_selection_data_get_uris(selection_data);
  if (uris == nullptr) {
    gtk_drag_finish(context, FALSE, FALSE, time);
    return;
  }
  constexpr size_t kMaxInspectUris = 64;
  constexpr size_t kMaxDropFiles = 16;
  constexpr size_t kMaxDropPath = 1024;
  std::vector<std::string> paths;
  paths.reserve(kMaxDropFiles);
  for (size_t i = 0;
       uris[i] != nullptr && i < kMaxInspectUris && paths.size() < kMaxDropFiles;
       ++i) {
    if (g_ascii_strncasecmp(uris[i], "file://", 7) != 0) {
      continue;
    }
    g_autofree gchar* filename = g_filename_from_uri(uris[i], nullptr, nullptr);
    if (filename == nullptr) {
      continue;
    }
    const size_t len = std::strlen(filename);
    if (len == 0 || len > kMaxDropPath ||
        !g_utf8_validate(filename, static_cast<gssize>(len), nullptr)) {
      continue;
    }
    bool has_ctrl = false;
    for (size_t j = 0; j < len; ++j) {
      const unsigned char u = static_cast<unsigned char>(filename[j]);
      if (u < 0x20 || u == 0x7F) {
        has_ctrl = true;
        break;
      }
    }
    if (has_ctrl) {
      continue;
    }
    struct stat st{};
    if (lstat(filename, &st) != 0 || S_ISLNK(st.st_mode) || !S_ISREG(st.st_mode)) {
      continue;
    }
    if (len >= 8 && g_ascii_strcasecmp(filename + len - 8, ".desktop") == 0) {
      continue;
    }
    paths.emplace_back(filename, len);
  }
  g_strfreev(uris);

  if (!paths.empty()) {
    g_autoptr(FlValue) list = fl_value_new_list();
    for (const std::string& p : paths) {
      fl_value_append_take(list, fl_value_new_string(p.c_str()));
    }
    fl_method_channel_invoke_method(rw->channel, "dropFiles", list, nullptr,
                                    nullptr, nullptr);
    gtk_drag_finish(context, TRUE, FALSE, time);
  } else {
    gtk_drag_finish(context, FALSE, FALSE, time);
  }
}

static void set_window_accept_files(RunnerWindow* rw, gboolean take) {
  if (rw == nullptr || rw->window == nullptr) {
    return;
  }
  GtkWidget* widget = GTK_WIDGET(rw->window);
  if (take) {
    if (!rw->accept_files) {
      static gchar kUriListTarget[] = "text/uri-list";
      const GtkTargetEntry targets[] = {{kUriListTarget, 0, 0}};
      gtk_drag_dest_set(widget, GTK_DEST_DEFAULT_ALL, targets, 1,
                        GDK_ACTION_COPY);
      rw->accept_files = TRUE;
    }
    if (rw->drag_signal_id == 0) {
      rw->drag_signal_id = g_signal_connect(
          widget, "drag-data-received",
          G_CALLBACK(window_drag_data_received_cb), rw);
    }
  } else {
    if (rw->drag_signal_id != 0) {
      g_signal_handler_disconnect(widget, rw->drag_signal_id);
      rw->drag_signal_id = 0;
    }
    if (rw->accept_files) {
      gtk_drag_dest_unset(widget);
      rw->accept_files = FALSE;
    }
  }
}

static gboolean window_state_cb(GtkWidget* /*widget*/,
                                GdkEventWindowState* event,
                                gpointer user_data) {
  auto* rw = static_cast<RunnerWindow*>(user_data);
  if (rw != nullptr && rw->app != nullptr && rw->window != nullptr &&
      event != nullptr &&
      (event->changed_mask &
       (GDK_WINDOW_STATE_ICONIFIED | GDK_WINDOW_STATE_MAXIMIZED |
        GDK_WINDOW_STATE_FULLSCREEN | GDK_WINDOW_STATE_WITHDRAWN)) != 0) {
    dismiss_popups_for_owner(rw->app, rw->window, "move");
  }
  const gboolean max =
      (event->new_window_state & GDK_WINDOW_STATE_MAXIMIZED) != 0;
  if (max != rw->maximized) {
    rw->maximized = max;
    if (rw->moved_timer_id != 0) {
      g_source_remove(rw->moved_timer_id);
      rw->moved_timer_id = 0;
    }
    rw->suppress_moved_until_us = g_get_monotonic_time() + 200000;
    update_rounded_shape(rw);
    if (rw->channel != nullptr) {
      g_autoptr(FlValue) val = fl_value_new_bool(max);
      fl_method_channel_invoke_method(rw->channel, "maximized", val, nullptr,
                                      nullptr, nullptr);
    }
  }
  return FALSE;
}

#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"

static bool has_status_notifier_watcher() {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GDBusConnection) bus =
      g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (bus == nullptr) {
    return false;
  }
  g_autoptr(GVariant) res = g_dbus_connection_call_sync(
      bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "NameHasOwner",
      g_variant_new("(s)", "org.kde.StatusNotifierWatcher"),
      G_VARIANT_TYPE("(b)"), G_DBUS_CALL_FLAGS_NONE, 250, nullptr, nullptr);
  if (res == nullptr) {
    return false;
  }
  gboolean has_owner = FALSE;
  g_variant_get(res, "(b)", &has_owner);
  if (has_owner == FALSE) {
    return false;
  }
  // Check IsStatusNotifierHostRegistered as well so stock GNOME or a daemon
  // without an active tray host does not claim a visible tray icon exists.
  g_autoptr(GVariant) prop = g_dbus_connection_call_sync(
      bus, "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
      "org.freedesktop.DBus.Properties", "Get",
      g_variant_new("(ss)", "org.kde.StatusNotifierWatcher",
                    "IsStatusNotifierHostRegistered"),
      G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NONE, 250, nullptr, nullptr);
  if (prop != nullptr) {
    g_autoptr(GVariant) val = nullptr;
    g_variant_get(prop, "(v)", &val);
    if (val != nullptr && g_variant_is_of_type(val, G_VARIANT_TYPE_BOOLEAN)) {
      return g_variant_get_boolean(val) != FALSE;
    }
  }
  return true;
}

static bool tray_is_embedded(MyApplication* app) {
  if (app == nullptr) {
    return false;
  }
  if (app->indicator != nullptr) {
    return has_status_notifier_watcher();
  }
  return app->tray_icon != nullptr &&
         gtk_status_icon_is_embedded(app->tray_icon) != FALSE;
}

static void show_main_window(MyApplication* app) {
  if (app == nullptr || app->main_win == nullptr ||
      app->main_win->window == nullptr) {
    return;
  }
  GtkWindow* win = app->main_win->window;
  gtk_widget_show(GTK_WIDGET(win));
  gtk_window_deiconify(win);
  gtk_window_present(win);
  if (app->main_win->channel != nullptr) {
    fl_method_channel_invoke_method(app->main_win->channel, "shown", nullptr,
                                    nullptr, nullptr, nullptr);
  }
}

static void send_tray_action(MyApplication* app, const char* action) {
  if (app == nullptr || app->main_win == nullptr ||
      app->main_win->channel == nullptr || action == nullptr) {
    return;
  }
  g_autoptr(FlValue) val = fl_value_new_string(action);
  fl_method_channel_invoke_method(app->main_win->channel, "trayAction", val,
                                  nullptr, nullptr, nullptr);
}

static void tray_menu_item_cb(GtkMenuItem* item, gpointer user_data) {
  auto* app = static_cast<MyApplication*>(user_data);
  const auto* id =
      static_cast<const char*>(g_object_get_data(G_OBJECT(item), "tray-id"));
  if (app == nullptr || id == nullptr || id[0] == '\0') {
    return;
  }
  if (strcmp(id, "exit") == 0) {
    if (!request_clean_exit(app)) {
      quit_application_now(app);
    }
    return;
  }
  const bool has_custom_menu =
      app->tray_items != nullptr && !app->tray_items->empty();
  if (strcmp(id, "open") == 0 && has_custom_menu) {
    send_tray_action(app, "trayClick");
    return;
  }
  if (strcmp(id, "open") == 0 || strcmp(id, "servers") == 0 ||
      (!can_create_secondary_gl_view(app) &&
       (strcmp(id, "games") == 0 || strcmp(id, "settings") == 0))) {
    show_main_window(app);
  }
  send_tray_action(app, id);
}

static void tray_activate_cb(GtkStatusIcon* /*icon*/, gpointer user_data) {
  auto* app = static_cast<MyApplication*>(user_data);
  show_main_window(app);
  send_tray_action(app, "trayClick");
}

static GtkWidget* build_tray_menu(MyApplication* app) {
  GtkWidget* menu = gtk_menu_new();
  g_object_ref_sink(menu);
  const bool has_items =
      app->tray_items != nullptr && !app->tray_items->empty();
  if (has_items) {
    for (const TrayItem& entry : *app->tray_items) {
      if (entry.id.empty()) {
        gtk_menu_shell_append(GTK_MENU_SHELL(menu),
                              gtk_separator_menu_item_new());
        continue;
      }
      GtkWidget* mi = nullptr;
      if (entry.checked) {
        mi = gtk_check_menu_item_new_with_label(entry.label.c_str());
        gtk_check_menu_item_set_active(GTK_CHECK_MENU_ITEM(mi), TRUE);
      } else {
        mi = gtk_menu_item_new_with_label(entry.label.c_str());
      }
      g_object_set_data_full(G_OBJECT(mi), "tray-id",
                             g_strdup(entry.id.c_str()), g_free);
      g_signal_connect(mi, "activate", G_CALLBACK(tray_menu_item_cb), app);
      gtk_menu_shell_append(GTK_MENU_SHELL(menu), mi);
    }
  } else {
    GtkWidget* open_mi = gtk_menu_item_new_with_label("Open reHLSW");
    g_object_set_data_full(G_OBJECT(open_mi), "tray-id", g_strdup("open"),
                           g_free);
    g_signal_connect(open_mi, "activate", G_CALLBACK(tray_menu_item_cb), app);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), open_mi);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
    GtkWidget* exit_mi = gtk_menu_item_new_with_label("Exit reHLSW");
    g_object_set_data_full(G_OBJECT(exit_mi), "tray-id", g_strdup("exit"),
                           g_free);
    g_signal_connect(exit_mi, "activate", G_CALLBACK(tray_menu_item_cb), app);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), exit_mi);
  }
  gtk_widget_show_all(menu);
  return menu;
}

static void refresh_app_indicator_menu(MyApplication* app) {
  if (app != nullptr && app->indicator != nullptr &&
      app->indicator_set_menu != nullptr) {
    GtkWidget* old_menu = app->tray_menu;
    GtkWidget* new_menu = build_tray_menu(app);
    app->tray_menu = new_menu;
    app->indicator_set_menu(app->indicator, GTK_MENU(new_menu));
    if (old_menu != nullptr) {
      gtk_widget_destroy(old_menu);
      g_object_unref(old_menu);
    }
  }
}

static void tray_popup_menu_cb(GtkStatusIcon* icon, guint button,
                               guint activate_time, gpointer user_data) {
  auto* app = static_cast<MyApplication*>(user_data);
  GtkWidget* old_menu = app->tray_menu;
  GtkWidget* new_menu = build_tray_menu(app);
  app->tray_menu = new_menu;
  if (old_menu != nullptr) {
    gtk_widget_destroy(old_menu);
    g_object_unref(old_menu);
  }
  gtk_menu_popup(GTK_MENU(new_menu), nullptr, nullptr,
                 gtk_status_icon_position_menu, icon, button, activate_time);
}

static bool setup_app_indicator(MyApplication* app, const gchar* icon_dir) {
  if (app->indicator != nullptr || icon_dir == nullptr ||
      !has_status_notifier_watcher()) {
    return false;
  }
  void* lib = dlopen("libayatana-appindicator3.so.1", RTLD_LAZY | RTLD_LOCAL);
  if (lib == nullptr) {
    lib = dlopen("libappindicator3.so.1", RTLD_LAZY | RTLD_LOCAL);
  }
  if (lib == nullptr) {
    return false;
  }
  auto new_fn = reinterpret_cast<AppIndicatorNewWithPathFn>(
      dlsym(lib, "app_indicator_new_with_path"));
  auto status_fn = reinterpret_cast<AppIndicatorSetStatusFn>(
      dlsym(lib, "app_indicator_set_status"));
  auto menu_fn = reinterpret_cast<AppIndicatorSetMenuFn>(
      dlsym(lib, "app_indicator_set_menu"));
  auto title_fn = reinterpret_cast<AppIndicatorSetTitleFn>(
      dlsym(lib, "app_indicator_set_title"));
  if (new_fn == nullptr || status_fn == nullptr || menu_fn == nullptr) {
    dlclose(lib);
    return false;
  }
  // 0 = APP_INDICATOR_CATEGORY_APPLICATION_STATUS, 1 = APP_INDICATOR_STATUS_ACTIVE
  gpointer ind = new_fn("rehlsw", "rehlsw", 0, icon_dir);
  if (ind == nullptr) {
    // Do not dlclose after calling new_fn: GTypes registered in GLib cannot be unloaded.
    return false;
  }
  app->indicator_lib = lib;
  app->indicator = ind;
  app->indicator_set_status = status_fn;
  app->indicator_set_menu = menu_fn;
  if (title_fn != nullptr) {
    title_fn(ind, "reHLSW");
  }
  status_fn(ind, 1);
  refresh_app_indicator_menu(app);
  return true;
}

static void setup_tray_icon(MyApplication* app, const gchar* icon_path,
                            const gchar* icon_dir) {
  if (icon_path == nullptr || !g_file_test(icon_path, G_FILE_TEST_EXISTS)) {
    return;
  }
  if (setup_app_indicator(app, icon_dir)) {
    return;
  }
  if (app->tray_icon != nullptr) {
    return;
  }
  app->tray_icon = gtk_status_icon_new_from_file(icon_path);
  if (app->tray_icon != nullptr) {
    gtk_status_icon_set_tooltip_text(app->tray_icon, "reHLSW");
    gtk_status_icon_set_visible(app->tray_icon, TRUE);
    g_signal_connect(app->tray_icon, "activate", G_CALLBACK(tray_activate_cb),
                     app);
    g_signal_connect(app->tray_icon, "popup-menu",
                     G_CALLBACK(tray_popup_menu_cb), app);
  }
}

static void teardown_tray_icon(MyApplication* app) {
  if (app == nullptr) {
    return;
  }
  if (app->indicator != nullptr) {
    if (app->indicator_set_status != nullptr) {
      app->indicator_set_status(app->indicator, 0);
    }
    g_clear_object(&app->indicator);
  }
  if (app->tray_menu != nullptr) {
    gtk_widget_destroy(app->tray_menu);
    g_object_unref(app->tray_menu);
    app->tray_menu = nullptr;
  }
  if (app->tray_icon != nullptr) {
    g_signal_handlers_disconnect_by_data(app->tray_icon, app);
    gtk_status_icon_set_visible(app->tray_icon, FALSE);
    g_clear_object(&app->tray_icon);
  }
  // Never dlclose indicator_lib after AppIndicator registered static GTypes in GLib.
  app->indicator_lib = nullptr;
  app->indicator_set_status = nullptr;
  app->indicator_set_menu = nullptr;
}

#pragma GCC diagnostic pop

static gboolean window_delete_cb(GtkWidget* /*widget*/, GdkEvent* /*event*/,
                                 gpointer user_data) {
  auto* rw = static_cast<RunnerWindow*>(user_data);
  if (rw->is_main && !rw->app_close) {
    if (rw->app != nullptr && !rw->app->exit_requested &&
        tray_is_embedded(rw->app)) {
      cancel_active_file_dialog(rw->app);
      dismiss_all_popups(rw->app, "ownerClosed");
      gtk_widget_hide(GTK_WIDGET(rw->window));
      send_tray_action(rw->app, "closedToTray");
      return TRUE;
    }
    if (rw->app != nullptr && request_clean_exit(rw->app)) {
      return TRUE;
    }
    if (rw->app != nullptr) {
      quit_application_now(rw->app);
      return TRUE;
    }
    return FALSE;
  }
  if (rw->ask_close && !rw->app_close && rw->channel != nullptr) {
    g_autoptr(FlValue) val = fl_value_new_bool(TRUE);
    fl_method_channel_invoke_method(rw->channel, "closeAsked", val, nullptr,
                                    nullptr, nullptr);
    return TRUE;
  }
  return FALSE;
}

static void close_all_children(MyApplication* app) {
  if (app->views == nullptr) {
    return;
  }
  std::vector<GtkWindow*> to_close;
  to_close.reserve(app->views->size());
  for (RunnerWindow* w : *app->views) {
    if (w->window != nullptr) {
      w->app_close = TRUE;
      g_object_ref(w->window);
      to_close.push_back(w->window);
    }
  }
  for (GtkWindow* w : to_close) {
    if (!gtk_widget_in_destruction(GTK_WIDGET(w))) {
      gtk_widget_destroy(GTK_WIDGET(w));
    }
    g_object_unref(w);
  }
}

static void cancel_exit_fallback_timer(MyApplication* app) {
  if (app != nullptr && app->exit_fallback_timer_id != 0) {
    g_source_remove(app->exit_fallback_timer_id);
    app->exit_fallback_timer_id = 0;
  }
}

static void quit_application_now(MyApplication* app) {
  if (app == nullptr) {
    return;
  }
  cancel_exit_fallback_timer(app);
  app->exit_requested = TRUE;
  cancel_active_file_dialog(app);
  teardown_popups(app);
  teardown_tray_icon(app);
  close_all_children(app);
  if (app->main_win != nullptr && app->main_win->window != nullptr) {
    GtkWindow* main_window = app->main_win->window;
    app->main_win->app_close = TRUE;
    if (!gtk_widget_in_destruction(GTK_WIDGET(main_window))) {
      gtk_widget_destroy(GTK_WIDGET(main_window));
    }
  }
  g_application_quit(G_APPLICATION(app));
}

static gboolean exit_fallback_timer_cb(gpointer user_data) {
  auto* app = static_cast<MyApplication*>(user_data);
  if (app == nullptr) {
    return G_SOURCE_REMOVE;
  }
  app->exit_fallback_timer_id = 0;
  quit_application_now(app);
  return G_SOURCE_REMOVE;
}

static bool request_clean_exit(MyApplication* app) {
  if (app == nullptr) {
    return false;
  }
  if (app->exit_requested) {
    return app->exit_fallback_timer_id != 0;
  }
  if (app->main_win == nullptr || app->main_win->channel == nullptr) {
    return false;
  }
  app->exit_requested = TRUE;
  cancel_exit_fallback_timer(app);
  app->exit_fallback_timer_id =
      g_timeout_add(3500, exit_fallback_timer_cb, app);
  cancel_active_file_dialog(app);
  dismiss_all_popups(app, "ownerClosed");
  teardown_tray_icon(app);
  send_tray_action(app, "exit");
  return true;
}

static gboolean window_focus_check_idle_cb(gpointer user_data) {
  auto* rw = static_cast<RunnerWindow*>(user_data);
  rw->focus_check_idle_id = 0;
  if (rw->app == nullptr || rw->window == nullptr ||
      !has_active_focusable_popup(rw->app)) {
    return G_SOURCE_REMOVE;
  }
  if (gtk_window_is_active(rw->window) ||
      is_any_active_popup_window_active(rw->app)) {
    return G_SOURCE_REMOVE;
  }
  dismiss_popups_for_owner(rw->app, rw->window, "blur");
  return G_SOURCE_REMOVE;
}

static gboolean window_focus_out_cb(GtkWidget* /*widget*/,
                                    GdkEventFocus* /*event*/,
                                    gpointer user_data) {
  auto* rw = static_cast<RunnerWindow*>(user_data);
  if (rw == nullptr || rw->app == nullptr || rw->window == nullptr) {
    return FALSE;
  }
  if (!has_active_focusable_popup(rw->app)) {
    dismiss_popups_for_owner(rw->app, rw->window, "blur");
  } else if (rw->focus_check_idle_id == 0) {
    rw->focus_check_idle_id = g_idle_add(window_focus_check_idle_cb, rw);
  }
  return FALSE;
}

static gboolean window_button_press_cb(GtkWidget* /*widget*/,
                                       GdkEventButton* /*event*/,
                                       gpointer user_data) {
  auto* rw = static_cast<RunnerWindow*>(user_data);
  if (rw != nullptr && rw->app != nullptr && has_active_popup(rw->app)) {
    dismiss_all_popups(rw->app, "outside");
  }
  return FALSE;
}

static void window_destroy_cb(GtkWidget* widget, gpointer user_data) {
  auto* rw = static_cast<RunnerWindow*>(user_data);
  MyApplication* app = rw->app;
  GtkWindow* destroyed_win = rw->window;
  if (rw->view != nullptr) {
    g_signal_handlers_disconnect_by_data(rw->view, rw);
  }
  if (widget != nullptr) {
    g_signal_handlers_disconnect_by_data(widget, rw);
  }
  rw->drag_signal_id = 0;
  rw->accept_files = FALSE;
  rw->window = nullptr;
  rw->view = nullptr;
  clear_runner_window_refs(rw);
  if (rw->is_main) {
    if (app != nullptr && app->main_win == rw) {
      cancel_exit_fallback_timer(app);
      cancel_active_file_dialog(app);
      teardown_popups(app);
      app->main_win = nullptr;
      close_all_children(app);
    } else if (app != nullptr && destroyed_win != nullptr &&
               app->active_file_dialog != nullptr &&
               app->active_file_dialog_owner == destroyed_win) {
      cancel_active_file_dialog(app);
    }
  } else {
    if (app != nullptr && destroyed_win != nullptr) {
      if (app->active_file_dialog != nullptr &&
          app->active_file_dialog_owner == destroyed_win) {
        cancel_active_file_dialog(app);
      }
      dismiss_popups_for_owner(app, destroyed_win, "ownerClosed");
    }
    if (app != nullptr && app->views != nullptr) {
      auto it = std::find(app->views->begin(), app->views->end(), rw);
      if (it != app->views->end()) {
        app->views->erase(it);
      }
    }
  }
  delete rw;
}

static void first_frame_cb(FlView* view, gpointer user_data) {
  auto* app = static_cast<MyApplication*>(user_data);
  if (app != nullptr && app->start_hidden && tray_is_embedded(app)) {
    return;
  }
  GtkWidget* toplevel =
      (app != nullptr && app->main_win != nullptr &&
       app->main_win->window != nullptr)
          ? GTK_WIDGET(app->main_win->window)
          : gtk_widget_get_toplevel(GTK_WIDGET(view));
  if (toplevel != nullptr && GTK_IS_WINDOW(toplevel)) {
    gtk_widget_show(toplevel);
  }
}

static RunnerWindow* attach_runner_window(MyApplication* app, GtkWindow* window,
                                          FlView* view, const std::string& kind,
                                          gboolean is_main);

static GtkWindow* find_window_by_view_id(MyApplication* app, int64_t view_id) {
  if (app->main_win != nullptr &&
      (view_id == 0 || app->main_win->view_id == view_id)) {
    return app->main_win->window;
  }
  if (app->views != nullptr) {
    for (RunnerWindow* w : *app->views) {
      if (w->view_id == view_id) {
        return w->window;
      }
    }
  }
  return nullptr;
}

static bool rect_contains_point(const GdkRectangle& r, gint px, gint py) {
  return px >= r.x && px < r.x + r.width && py >= r.y && py < r.y + r.height;
}

struct X11Placement {
  gint w;
  gint h;
  gint x;
  gint y;
  bool use_pos;
  bool use_center;
};

static X11Placement resolve_x11_window_placement(GtkWindow* win,
                                                 GtkWindow* ref_win,
                                                 gint req_w,
                                                 gint req_h,
                                                 bool has_pos,
                                                 double req_x,
                                                 double req_y,
                                                 bool centre) {
  X11Placement out = {req_w, req_h, 0, 0, false, centre};
  GdkDisplay* display = win != nullptr
                            ? gtk_widget_get_display(GTK_WIDGET(win))
                            : gdk_display_get_default();
  if (display == nullptr) {
    display = gdk_display_get_default();
  }
  if (display == nullptr) {
    if (!centre && has_pos && std::isfinite(req_x) && std::isfinite(req_y) &&
        req_x > -90000.0 && req_y > -90000.0 && req_x < 1000000.0 &&
        req_y < 1000000.0) {
      out.x = static_cast<gint>(std::lround(req_x));
      out.y = static_cast<gint>(std::lround(req_y));
      out.use_pos = true;
    }
    return out;
  }

  std::vector<GdkRectangle> works;
  const int n_mon = gdk_display_get_n_monitors(display);
  works.reserve(n_mon > 0 ? static_cast<size_t>(n_mon) : 0);
  for (int i = 0; i < n_mon; ++i) {
    GdkMonitor* mon = gdk_display_get_monitor(display, i);
    if (mon == nullptr) {
      continue;
    }
    GdkRectangle wa{};
    gdk_monitor_get_workarea(mon, &wa);
    if (wa.width > 0 && wa.height > 0) {
      works.push_back(wa);
    }
  }

  if (!centre && has_pos && std::isfinite(req_x) && std::isfinite(req_y) &&
      req_x > -90000.0 && req_y > -90000.0 && req_x < 1000000.0 &&
      req_y < 1000000.0 && !works.empty()) {
    const gint rx = static_cast<gint>(std::lround(req_x));
    const gint ry = static_cast<gint>(std::lround(req_y));
    const gint anchor_y = ry + 16;
    const GdkRectangle* found = nullptr;

    for (const GdkRectangle& wa : works) {
      const gint probe_w =
          (wa.width >= 200 && req_w > wa.width) ? wa.width : req_w;
      if (rect_contains_point(wa, rx, anchor_y) &&
          rect_contains_point(wa, rx + probe_w / 2, anchor_y)) {
        found = &wa;
        break;
      }
    }
    if (found == nullptr) {
      for (const GdkRectangle& wa : works) {
        const gint probe_w =
            (wa.width >= 200 && req_w > wa.width) ? wa.width : req_w;
        if (rect_contains_point(wa, rx + probe_w / 2, anchor_y)) {
          found = &wa;
          break;
        }
      }
    }
    if (found == nullptr) {
      for (const GdkRectangle& wa : works) {
        if (rect_contains_point(wa, rx, anchor_y)) {
          found = &wa;
          break;
        }
      }
    }

    if (found != nullptr) {
      gint w = req_w;
      gint h = req_h;
      if (found->width >= 200 && w > found->width) {
        w = found->width;
      }
      if (found->height >= 200 && h > found->height) {
        h = found->height;
      }
      gint cx = rx;
      gint cy = ry;
      if (static_cast<int64_t>(cx) + w >
          static_cast<int64_t>(found->x) + found->width) {
        cx = found->x + found->width - w;
      }
      if (cx < found->x) {
        cx = found->x;
      }
      if (static_cast<int64_t>(cy) + h >
          static_cast<int64_t>(found->y) + found->height) {
        cy = found->y + found->height - h;
      }
      if (cy < found->y) {
        cy = found->y;
      }
      out.w = w;
      out.h = h;
      out.x = cx;
      out.y = cy;
      out.use_pos = true;
      out.use_center = false;
      return out;
    }
  }

  GdkMonitor* fallback_mon = nullptr;
  GdkWindow* ref_gdk =
      ref_win != nullptr ? gtk_widget_get_window(GTK_WIDGET(ref_win)) : nullptr;
  if (ref_gdk != nullptr) {
    fallback_mon = gdk_display_get_monitor_at_window(display, ref_gdk);
  }
  if (fallback_mon == nullptr) {
    fallback_mon = gdk_display_get_primary_monitor(display);
  }
  if (fallback_mon == nullptr && n_mon > 0) {
    fallback_mon = gdk_display_get_monitor(display, 0);
  }
  GdkRectangle wa = {0, 0, 0, 0};
  if (fallback_mon != nullptr) {
    gdk_monitor_get_workarea(fallback_mon, &wa);
  }
  gint w = req_w;
  gint h = req_h;
  if (wa.width >= 200 && w > wa.width) {
    w = wa.width;
  }
  if (wa.height >= 200 && h > wa.height) {
    h = wa.height;
  }
  out.w = w;
  out.h = h;
  const bool should_center = centre || has_pos;
  out.use_center = should_center;
  if (should_center && wa.width > 0 && wa.height > 0) {
    out.x = wa.x + std::max(0, (wa.width - w) / 2);
    out.y = wa.y + std::max(0, (wa.height - h) / 2);
    out.use_pos = true;
  }
  return out;
}

static void cancel_active_file_dialog(MyApplication* app) {
  if (app == nullptr) {
    return;
  }
  GtkNativeDialog* dialog = app->active_file_dialog;
  FlMethodCall* call = app->active_file_dialog_call;
  const gulong handler_id = app->active_file_dialog_handler_id;
  app->active_file_dialog = nullptr;
  app->active_file_dialog_owner = nullptr;
  app->active_file_dialog_call = nullptr;
  app->active_file_dialog_handler_id = 0;

  if (dialog != nullptr) {
    if (handler_id != 0 &&
        g_signal_handler_is_connected(dialog, handler_id)) {
      g_signal_handler_disconnect(dialog, handler_id);
    }
    gtk_native_dialog_hide(dialog);
    g_object_unref(dialog);
  }
  if (call != nullptr) {
    g_autoptr(FlValue) null_val = fl_value_new_null();
    fl_method_call_respond_success(call, null_val, nullptr);
    g_object_unref(call);
  }
}

static void file_dialog_response_cb(GtkNativeDialog* dialog, gint response_id,
                                    gpointer user_data) {
  auto* app = static_cast<MyApplication*>(user_data);
  if (app == nullptr || dialog == nullptr ||
      dialog != app->active_file_dialog) {
    return;
  }
  FlMethodCall* call = app->active_file_dialog_call;
  const gulong handler_id = app->active_file_dialog_handler_id;
  app->active_file_dialog = nullptr;
  app->active_file_dialog_owner = nullptr;
  app->active_file_dialog_call = nullptr;
  app->active_file_dialog_handler_id = 0;

  if (handler_id != 0 && g_signal_handler_is_connected(dialog, handler_id)) {
    g_signal_handler_disconnect(dialog, handler_id);
  }

  g_autoptr(FlValue) out = nullptr;
  if (response_id == GTK_RESPONSE_ACCEPT) {
    gchar* filename = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
    if (filename != nullptr) {
      if (filename[0] != '\0') {
        out = fl_value_new_string(filename);
      }
      g_free(filename);
    }
  }
  if (out == nullptr) {
    out = fl_value_new_null();
  }

  if (call != nullptr) {
    g_autoptr(GError) error = nullptr;
    if (!fl_method_call_respond_success(call, out, &error)) {
      g_warning("Failed to send fileDialog response: %s",
                error != nullptr ? error->message : "unknown");
    }
    g_object_unref(call);
  }
  g_object_unref(dialog);
}

static void handle_file_dialog(RunnerWindow* rw, FlValue* args,
                               FlMethodCall* method_call) {
  if (rw == nullptr || rw->app == nullptr ||
      rw->app->active_file_dialog != nullptr || rw->app->exit_requested) {
    g_autoptr(FlValue) null_val = fl_value_new_null();
    g_autoptr(GError) error = nullptr;
    if (!fl_method_call_respond_success(method_call, null_val, &error)) {
      g_warning("Failed to send fileDialog response: %s",
                error != nullptr ? error->message : "unknown");
    }
    return;
  }
  MyApplication* app = rw->app;
  dismiss_all_popups(app, "blur");

  const gchar* mode = read_string(args, "mode");
  GtkFileChooserAction action = GTK_FILE_CHOOSER_ACTION_OPEN;
  if (mode != nullptr) {
    if (strcmp(mode, "folder") == 0) {
      action = GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER;
    } else if (strcmp(mode, "save") == 0) {
      action = GTK_FILE_CHOOSER_ACTION_SAVE;
    }
  }

  const std::string title = sanitize_title_utf8(read_string(args, "title"));
  GtkFileChooserNative* native = gtk_file_chooser_native_new(
      !title.empty() ? title.c_str() : "reHLSW", rw->window, action, nullptr,
      nullptr);
  if (native == nullptr) {
    g_autoptr(FlValue) null_val = fl_value_new_null();
    g_autoptr(GError) error = nullptr;
    if (!fl_method_call_respond_success(method_call, null_val, &error)) {
      g_warning("Failed to send fileDialog response: %s",
                error != nullptr ? error->message : "unknown");
    }
    return;
  }
  gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(native), TRUE);

  GtkFileChooser* chooser = GTK_FILE_CHOOSER(native);
  if (action == GTK_FILE_CHOOSER_ACTION_SAVE) {
    gtk_file_chooser_set_do_overwrite_confirmation(chooser, TRUE);
  }

  const gchar* initial_dir = read_string(args, "initialDir");
  if (initial_dir != nullptr && initial_dir[0] != '\0' &&
      g_file_test(initial_dir, G_FILE_TEST_IS_DIR)) {
    gtk_file_chooser_set_current_folder(chooser, initial_dir);
  }

  const gchar* default_name = read_string(args, "defaultName");
  if (action == GTK_FILE_CHOOSER_ACTION_SAVE && default_name != nullptr &&
      default_name[0] != '\0' && g_utf8_validate(default_name, -1, nullptr)) {
    gtk_file_chooser_set_current_name(chooser, default_name);
  }

  FlValue* ext_val = lookup_arg(args, "extensions");
  if (action != GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER && ext_val != nullptr &&
      fl_value_get_type(ext_val) == FL_VALUE_TYPE_LIST &&
      fl_value_get_length(ext_val) > 0) {
    GtkFileFilter* filter = gtk_file_filter_new();
    std::string label;
    size_t added = 0;
    const size_t count = fl_value_get_length(ext_val);
    for (size_t i = 0; i < count && added < 32; ++i) {
      FlValue* item = fl_value_get_list_value(ext_val, i);
      if (item == nullptr || fl_value_get_type(item) != FL_VALUE_TYPE_STRING) {
        continue;
      }
      const gchar* raw = fl_value_get_string(item);
      if (raw == nullptr) {
        continue;
      }
      while (*raw == '*' || *raw == '.') {
        ++raw;
      }
      const size_t len = std::strlen(raw);
      if (len == 0 || len > 32) {
        continue;
      }
      bool valid = true;
      for (size_t j = 0; j < len; ++j) {
        const unsigned char u = static_cast<unsigned char>(raw[j]);
        if (u <= 0x20 || u == 0x7F || u == '/' || u == '\\') {
          valid = false;
          break;
        }
      }
      if (!valid) {
        continue;
      }
      std::string ext_lower(raw, len);
      std::string ext_upper(raw, len);
      for (size_t j = 0; j < len; ++j) {
        const unsigned char u = static_cast<unsigned char>(raw[j]);
        if (u >= 'A' && u <= 'Z') {
          ext_lower[j] = static_cast<char>(u + ('a' - 'A'));
        } else if (u >= 'a' && u <= 'z') {
          ext_upper[j] = static_cast<char>(u - ('a' - 'A'));
        }
      }
      const std::string pat_lower = "*." + ext_lower;
      gtk_file_filter_add_pattern(filter, pat_lower.c_str());
      if (ext_upper != ext_lower) {
        const std::string pat_upper = "*." + ext_upper;
        gtk_file_filter_add_pattern(filter, pat_upper.c_str());
      }
      if (!label.empty()) {
        label += ", ";
      }
      label += pat_lower;
      ++added;
    }
    if (added > 0) {
      gtk_file_filter_set_name(filter, label.c_str());
      gtk_file_chooser_add_filter(chooser, filter);
      GtkFileFilter* all_filter = gtk_file_filter_new();
      gtk_file_filter_set_name(all_filter, "*");
      gtk_file_filter_add_pattern(all_filter, "*");
      gtk_file_chooser_add_filter(chooser, all_filter);
    } else {
      g_object_ref_sink(filter);
      g_object_unref(filter);
    }
  }

  app->active_file_dialog = GTK_NATIVE_DIALOG(native);
  app->active_file_dialog_owner = rw->window;
  app->active_file_dialog_call = FL_METHOD_CALL(g_object_ref(method_call));
  app->active_file_dialog_handler_id = g_signal_connect(
      native, "response", G_CALLBACK(file_dialog_response_cb), app);
  gtk_native_dialog_show(GTK_NATIVE_DIALOG(native));
}

static FlValue* handle_open_window(MyApplication* app, FlValue* args) {
  if (app->main_win == nullptr || app->main_win->view == nullptr ||
      app->views == nullptr) {
    return fl_value_new_null();
  }
  // Guard against libepoxy abort on OpenGL < 3.0 / GLES 2.0 GPUs without glBlitFramebuffer.
  if (!can_create_secondary_gl_view(app)) {
    return fl_value_new_null();
  }
  const gchar* kind_c = read_string(args, "kind");
  if (kind_c == nullptr || kind_c[0] == '\0') {
    return fl_value_new_null();
  }
  std::string kind(kind_c);
  if (kind.size() > 32) {
    return fl_value_new_null();
  }

  if (app->views != nullptr) {
    for (RunnerWindow* existing : *app->views) {
      if (existing->kind == kind && existing->window != nullptr) {
        gtk_window_present(existing->window);
        return fl_value_new_int(existing->view_id);
      }
    }
  }

  double width = 500.0;
  double height = 400.0;
  read_double(args, "width", &width);
  read_double(args, "height", &height);
  if (!std::isfinite(width) || width < 100.0 || width > 10000.0) {
    width = 500.0;
  }
  if (!std::isfinite(height) || height < 100.0 || height > 10000.0) {
    height = 400.0;
  }

  GtkWindow* win = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
  GdkScreen* child_screen = gtk_window_get_screen(win);
  gboolean child_composited = FALSE;
  if (child_screen != nullptr && gdk_screen_is_composited(child_screen)) {
    GdkVisual* visual = gdk_screen_get_rgba_visual(child_screen);
    if (visual != nullptr) {
      gtk_widget_set_visual(GTK_WIDGET(win), visual);
      gtk_widget_set_app_paintable(GTK_WIDGET(win), TRUE);
      child_composited = TRUE;
    }
  }
  gtk_window_set_decorated(win, FALSE);
  gtk_window_set_resizable(win, TRUE);

  const std::string title = sanitize_title_utf8(read_string(args, "title"));
  gtk_window_set_title(win, !title.empty() ? title.c_str() : "reHLSW");

  gboolean centre = FALSE;
  read_bool(args, "centre", &centre);
  double x = -100000.0;
  double y = -100000.0;
  const bool have_x = read_double(args, "x", &x) != FALSE;
  const bool have_y = read_double(args, "y", &y) != FALSE;
  const bool has_pos = have_x && have_y && std::isfinite(x) &&
                       std::isfinite(y) && x > -90000.0 && y > -90000.0;
  gint win_w = static_cast<gint>(std::lround(width));
  gint win_h = static_cast<gint>(std::lround(height));
  if (is_x11_window(win)) {
    const X11Placement placed = resolve_x11_window_placement(
        win, app->main_win != nullptr ? app->main_win->window : nullptr, win_w,
        win_h, has_pos, x, y, centre != FALSE);
    win_w = placed.w;
    win_h = placed.h;
    gtk_window_set_default_size(win, win_w, win_h);
    if (placed.use_center) {
      gtk_window_set_position(win, GTK_WIN_POS_CENTER);
    }
    if (placed.use_pos) {
      gtk_window_move(win, placed.x, placed.y);
    }
  } else {
    gtk_window_set_default_size(win, win_w, win_h);
    if (centre) {
      gtk_window_set_position(win, GTK_WIN_POS_CENTER);
    } else if (has_pos && x < 1000000.0 && y < 1000000.0) {
      gtk_window_move(win, static_cast<gint>(std::lround(x)),
                      static_cast<gint>(std::lround(y)));
    }
  }

  int64_t modal_owner = -1;
  if (read_int(args, "modalOwner", &modal_owner)) {
    GtkWindow* owner = find_window_by_view_id(app, modal_owner);
    if (owner != nullptr) {
      gtk_window_set_transient_for(win, owner);
      gtk_window_set_modal(win, TRUE);
    }
  }

  FlEngine* engine = fl_view_get_engine(app->main_win->view);
  if (engine == nullptr) {
    gtk_widget_destroy(GTK_WIDGET(win));
    return fl_value_new_null();
  }
  FlView* child_view = fl_view_new_for_engine(engine);
  if (child_view == nullptr) {
    gtk_widget_destroy(GTK_WIDGET(win));
    return fl_value_new_null();
  }
  GdkRGBA bg = {0.0, 0.0, 0.0, child_composited ? 0.0 : 1.0};
  fl_view_set_background_color(child_view, &bg);
  gtk_container_add(GTK_CONTAINER(win), GTK_WIDGET(child_view));
  gtk_widget_show_all(GTK_WIDGET(win));

  RunnerWindow* rw = attach_runner_window(app, win, child_view, kind, FALSE);
  rw->last_w = win_w;
  rw->last_h = win_h;
  if (app->views != nullptr) {
    app->views->push_back(rw);
  }
  return fl_value_new_int(rw->view_id);
}

static void window_method_call_cb(FlMethodChannel* /*channel*/,
                                  FlMethodCall* method_call,
                                  gpointer user_data) {
  auto* rw = static_cast<RunnerWindow*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;
  GtkWindow* window = rw->window;

  if (strcmp(method, "openWindow") == 0) {
    g_autoptr(FlValue) res = handle_open_window(rw->app, args);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(res));
  } else if (strcmp(method, "fileDialog") == 0) {
    handle_file_dialog(rw, args, method_call);
    return;
  } else if (strcmp(method, "setSize") == 0) {
    double width = 0.0;
    double height = 0.0;
    if (window != nullptr && read_double(args, "width", &width) &&
        read_double(args, "height", &height) && std::isfinite(width) &&
        std::isfinite(height) && width >= 100.0 && height >= 100.0 &&
        width <= 10000.0 && height <= 10000.0) {
      gint w = static_cast<gint>(std::lround(width));
      gint h = static_cast<gint>(std::lround(height));
      double x = -100000.0;
      double y = -100000.0;
      const bool have_x = read_double(args, "x", &x) != FALSE;
      const bool have_y = read_double(args, "y", &y) != FALSE;
      const bool has_pos = have_x && have_y && std::isfinite(x) &&
                           std::isfinite(y) && x > -90000.0 && y > -90000.0;
      gboolean centre = FALSE;
      read_bool(args, "centre", &centre);

      bool set_center = false;
      bool move_after = false;
      gint move_x = 0;
      gint move_y = 0;
      if (is_x11_window(window)) {
        const X11Placement placed = resolve_x11_window_placement(
            window, window, w, h, has_pos, x, y, centre != FALSE);
        w = placed.w;
        h = placed.h;
        set_center = placed.use_center;
        move_after = placed.use_pos;
        move_x = placed.x;
        move_y = placed.y;
      } else if (has_pos && x < 1000000.0 && y < 1000000.0) {
        move_after = true;
        move_x = static_cast<gint>(std::lround(x));
        move_y = static_cast<gint>(std::lround(y));
      } else if (centre) {
        set_center = true;
      }

      if (rw->moved_timer_id != 0) {
        g_source_remove(rw->moved_timer_id);
        rw->moved_timer_id = 0;
      }
      rw->suppress_moved_until_us = g_get_monotonic_time() + 250000;
      rw->last_w = w;
      rw->last_h = h;
      if (rw->fixed_size) {
        gtk_widget_set_size_request(GTK_WIDGET(window), w, h);
      }
      gtk_window_resize(window, w, h);
      if (set_center) {
        gtk_window_set_position(window, GTK_WIN_POS_CENTER);
      }
      if (move_after) {
        gtk_window_move(window, move_x, move_y);
      }
    }
  } else if (strcmp(method, "setFrame") == 0) {
    if (window != nullptr) {
      double grip = 6.0;
      double min_w = 0.0;
      double min_h = 0.0;
      const gboolean prev_lock = rw->lock_width;
      const gboolean prev_fixed = rw->fixed_size;
      gboolean lock_bool = FALSE;
      double lock_num = 0.0;
      if (read_bool(args, "lockWidth", &lock_bool)) {
        rw->lock_width = lock_bool;
      } else if (read_double(args, "lockWidth", &lock_num)) {
        rw->lock_width = (lock_num > 0.0) ? TRUE : FALSE;
      }
      if (read_double(args, "grip", &grip)) {
        const gboolean was_fixed = rw->fixed_size;
        rw->fixed_size = (grip <= 0.0) ? TRUE : FALSE;
        if (was_fixed && !rw->fixed_size) {
          gtk_widget_set_size_request(GTK_WIDGET(window), -1, -1);
        }
        gtk_window_set_resizable(window, rw->fixed_size ? FALSE : TRUE);
        if (rw->fixed_size && rw->last_w > 0 && rw->last_h > 0) {
          gtk_widget_set_size_request(GTK_WIDGET(window), rw->last_w,
                                      rw->last_h);
        } else if (was_fixed && !rw->fixed_size && rw->last_w > 0 &&
                   rw->last_h > 0) {
          gtk_window_resize(window, rw->last_w, rw->last_h);
        }
      }
      if (rw->fixed_size != prev_fixed || rw->lock_width != prev_lock) {
        reset_resize_cursor(rw);
      }
      if (read_double(args, "minWidth", &min_w) &&
          read_double(args, "minHeight", &min_h) && std::isfinite(min_w) &&
          std::isfinite(min_h) && min_w >= 100.0 && min_h >= 80.0 &&
          min_w <= 4000.0 && min_h <= 4000.0) {
        rw->min_w = static_cast<gint>(std::lround(min_w));
        rw->min_h = static_cast<gint>(std::lround(min_h));
        set_window_min_size(window, rw->min_w, rw->min_h, rw->lock_width);
      } else if (rw->lock_width != prev_lock && rw->min_w > 0 &&
                 rw->min_h > 0) {
        set_window_min_size(window, rw->min_w, rw->min_h, rw->lock_width);
      }
    }
    g_autoptr(FlValue) val = fl_value_new_bool(rw->composited);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(val));
  } else if (strcmp(method, "setTitle") == 0) {
    if (window != nullptr && args != nullptr &&
        fl_value_get_type(args) == FL_VALUE_TYPE_STRING) {
      const std::string title = sanitize_title_utf8(fl_value_get_string(args));
      if (!title.empty()) {
        gtk_window_set_title(window, title.c_str());
      }
    }
  } else if (strcmp(method, "minimize") == 0) {
    if (window != nullptr) {
      gtk_window_iconify(window);
    }
  } else if (strcmp(method, "maximize") == 0 ||
             strcmp(method, "toggleMaximize") == 0) {
    if (window != nullptr && !rw->fixed_size && !rw->lock_width) {
      if (is_window_maximized(rw)) {
        gtk_window_unmaximize(window);
      } else {
        gtk_window_maximize(window);
      }
    }
  } else if (strcmp(method, "startDrag") == 0) {
    if (window != nullptr) {
      GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(window));
      GdkDevice* weak_device =
          static_cast<GdkDevice*>(g_weak_ref_get(&rw->last_device));
      GdkDevice* device = weak_device;
      if (device == nullptr && gdk_win != nullptr) {
        GdkDisplay* dpy = gdk_window_get_display(gdk_win);
        GdkSeat* seat = dpy != nullptr ? gdk_display_get_default_seat(dpy) : nullptr;
        if (seat != nullptr) {
          device = gdk_seat_get_pointer(seat);
        }
      }
      gint root_x = static_cast<gint>(std::lround(rw->last_x_root));
      gint root_y = static_cast<gint>(std::lround(rw->last_y_root));
      if (device != nullptr) {
        gdk_device_get_position(device, nullptr, &root_x, &root_y);
      }
      if (gdk_win != nullptr && device != nullptr) {
        gdk_window_begin_move_drag_for_device(gdk_win, device, 1, root_x,
                                              root_y, rw->last_event_time);
      } else {
        gtk_window_begin_move_drag(window, 1, root_x, root_y,
                                   rw->last_event_time);
      }
      if (weak_device != nullptr) {
        g_object_unref(weak_device);
      }
    }
  } else if (strcmp(method, "askClose") == 0) {
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL) {
      rw->ask_close = fl_value_get_bool(args);
    }
  } else if (strcmp(method, "close") == 0) {
    if (window != nullptr) {
      if (rw->is_main && rw->app != nullptr && !rw->app->exit_requested &&
          tray_is_embedded(rw->app)) {
        cancel_active_file_dialog(rw->app);
        dismiss_all_popups(rw->app, "ownerClosed");
        gtk_widget_hide(GTK_WIDGET(window));
        send_tray_action(rw->app, "closedToTray");
      } else if (rw->is_main) {
        if (rw->app != nullptr && request_clean_exit(rw->app)) {
          // Hold off destruction until Dart finishes quitClean() and calls exitApp.
        } else {
          g_autoptr(FlValue) result = fl_value_new_null();
          g_autoptr(FlMethodResponse) ok_resp =
              FL_METHOD_RESPONSE(fl_method_success_response_new(result));
          fl_method_call_respond(method_call, ok_resp, nullptr);
          if (rw->app != nullptr) {
            quit_application_now(rw->app);
          } else {
            rw->app_close = TRUE;
            gtk_widget_destroy(GTK_WIDGET(window));
          }
          return;
        }
      } else {
        dismiss_popups_for_owner(rw->app, window, "ownerClosed");
        rw->app_close = TRUE;
        g_autoptr(FlValue) result = fl_value_new_null();
        g_autoptr(FlMethodResponse) ok_resp =
            FL_METHOD_RESPONSE(fl_method_success_response_new(result));
        fl_method_call_respond(method_call, ok_resp, nullptr);
        // Destroy directly instead of gtk_window_close(): GTK3 silently drops
        // synthetic GDK_DELETE events when another modal window holds the grab.
        gtk_widget_destroy(GTK_WIDGET(window));
        return;
      }
    }
  } else if (strcmp(method, "exitApp") == 0) {
    MyApplication* app = rw->app;
    g_autoptr(FlValue) result = fl_value_new_null();
    g_autoptr(FlMethodResponse) ok_resp =
        FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    fl_method_call_respond(method_call, ok_resp, nullptr);
    quit_application_now(app);
    return;
  } else if (strcmp(method, "activate") == 0) {
    if (window != nullptr) {
      if (rw->is_main) {
        show_main_window(rw->app);
      } else {
        gtk_widget_show(GTK_WIDGET(window));
        gtk_window_present(window);
      }
    }
  } else if (strcmp(method, "hideToTray") == 0) {
    gboolean hidden = FALSE;
    if (rw->app->main_win != nullptr && rw->app->main_win->window != nullptr &&
        tray_is_embedded(rw->app)) {
      cancel_active_file_dialog(rw->app);
      dismiss_all_popups(rw->app, "ownerClosed");
      gtk_widget_hide(GTK_WIDGET(rw->app->main_win->window));
      send_tray_action(rw->app, "hiddenToTray");
      hidden = TRUE;
    }
    g_autoptr(FlValue) val = fl_value_new_bool(hidden);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(val));
  } else if (strcmp(method, "startHidden") == 0) {
    rw->app->start_hidden = TRUE;
  } else if (strcmp(method, "setTrayMenu") == 0) {
    if (rw->app->tray_items != nullptr && args != nullptr &&
        fl_value_get_type(args) == FL_VALUE_TYPE_LIST) {
      rw->app->tray_items->clear();
      const size_t count = fl_value_get_length(args);
      for (size_t i = 0; i < count && rw->app->tray_items->size() < 24; ++i) {
        FlValue* item = fl_value_get_list_value(args, i);
        if (item == nullptr || fl_value_get_type(item) != FL_VALUE_TYPE_MAP) {
          continue;
        }
        const gchar* id = read_string(item, "id");
        const gchar* label = read_string(item, "label");
        gboolean checked = FALSE;
        read_bool(item, "checked", &checked);
        rw->app->tray_items->push_back(
            {truncate_utf8(id, 40), truncate_utf8(label, 160),
             checked != FALSE});
      }
      refresh_app_indicator_menu(rw->app);
    }
  } else if (strcmp(method, "handle") == 0) {
    g_autoptr(FlValue) val = fl_value_new_int(0);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(val));
  } else if (strcmp(method, "setTopmost") == 0) {
    if (window != nullptr) {
      gboolean topmost = FALSE;
      bool have_arg = false;
      if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL) {
        topmost = fl_value_get_bool(args);
        have_arg = true;
      } else if (read_bool(args, "topmost", &topmost)) {
        have_arg = true;
      }
      if (have_arg) {
        gtk_window_set_keep_above(GTK_WINDOW(window), topmost);
      }
    }
  } else if (strcmp(method, "acceptFiles") == 0) {
    if (window != nullptr) {
      const gboolean take =
          (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL &&
           fl_value_get_bool(args))
              ? TRUE
              : FALSE;
      set_window_accept_files(rw, take);
    }
  } else if (strcmp(method, "setPlace") == 0 ||
             strcmp(method, "setSmooth") == 0 ||
             strcmp(method, "uncloak") == 0 ||
             strcmp(method, "liveSize") == 0) {
    // Supported as no-op on Linux.
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  if (response == nullptr) {
    g_autoptr(FlValue) result = fl_value_new_null();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to send response on rehlsw/window: %s", error->message);
  }
}

static RunnerWindow* attach_runner_window(MyApplication* app, GtkWindow* window,
                                          FlView* view, const std::string& kind,
                                          gboolean is_main) {
  auto* rw = new RunnerWindow();
  rw->app = app;
  rw->window = window;
  rw->view = view;
  rw->channel = nullptr;
  rw->press_gesture = nullptr;
  rw->motion_controller = nullptr;
  rw->kind = kind;
  rw->view_id = fl_view_get_id(view);
  rw->last_x_root = 0.0;
  rw->last_y_root = 0.0;
  rw->last_event_time = GDK_CURRENT_TIME;
  g_weak_ref_init(&rw->last_device, nullptr);
  rw->maximized = is_window_maximized(rw) ? TRUE : FALSE;
  rw->ask_close = FALSE;
  rw->app_close = FALSE;
  rw->fixed_size = FALSE;
  rw->lock_width = FALSE;
  rw->is_main = is_main;
  GdkScreen* screen = gtk_window_get_screen(window);
  rw->composited = (screen != nullptr && gdk_screen_is_composited(screen) &&
                    gdk_screen_get_rgba_visual(screen) != nullptr &&
                    gtk_widget_get_app_paintable(GTK_WIDGET(window)))
                       ? TRUE
                       : FALSE;
  rw->last_edge = -1;
  rw->last_shape_w = 0;
  rw->last_shape_h = 0;
  rw->last_shape_max = FALSE;
  rw->last_w = 0;
  rw->last_h = 0;
  rw->min_w = 0;
  rw->min_h = 0;
  rw->accept_files = FALSE;
  rw->drag_signal_id = 0;
  rw->last_cfg_x = 0;
  rw->last_cfg_y = 0;
  rw->last_cfg_w = 0;
  rw->last_cfg_h = 0;
  rw->have_cfg = FALSE;
  rw->suppress_moved_until_us = 0;
  rw->moved_timer_id = 0;
  rw->focus_check_idle_id = 0;

  g_signal_connect(window, "destroy", G_CALLBACK(window_destroy_cb), rw);
  g_signal_connect(window, "delete-event", G_CALLBACK(window_delete_cb), rw);
  g_signal_connect(window, "window-state-event", G_CALLBACK(window_state_cb),
                   rw);
  g_signal_connect(window, "configure-event", G_CALLBACK(window_configure_cb),
                   rw);
  g_signal_connect(window, "focus-out-event", G_CALLBACK(window_focus_out_cb),
                   rw);
  g_signal_connect(view, "button-press-event",
                   G_CALLBACK(window_button_press_cb), rw);
  g_signal_connect(window, "size-allocate",
                   G_CALLBACK(window_size_allocate_cb), rw);

  rw->press_gesture = gtk_gesture_multi_press_new(GTK_WIDGET(window));
  gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(rw->press_gesture), 1);
  gtk_event_controller_set_propagation_phase(
      GTK_EVENT_CONTROLLER(rw->press_gesture), GTK_PHASE_CAPTURE);
  g_signal_connect(rw->press_gesture, "pressed", G_CALLBACK(window_press_cb),
                   rw);

  rw->motion_controller = gtk_event_controller_motion_new(GTK_WIDGET(window));
  gtk_event_controller_set_propagation_phase(rw->motion_controller,
                                             GTK_PHASE_CAPTURE);
  g_signal_connect(rw->motion_controller, "motion",
                   G_CALLBACK(window_motion_cb), rw);
  g_signal_connect(rw->motion_controller, "leave",
                   G_CALLBACK(window_motion_leave_cb), rw);

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  const std::string ch_name =
      is_main ? std::string("rehlsw/window")
              : ("rehlsw/window/" + std::to_string(rw->view_id));
  rw->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), ch_name.c_str(),
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(rw->channel, window_method_call_cb,
                                            rw, nullptr);
  return rw;
}

struct PopupSlot {
  MyApplication* app;
  int slot_index;
  GtkWindow* window;
  FlView* view;
  int64_t view_id;
  gboolean active;
  gboolean visible;
  gboolean focusable;
  gboolean is_submenu;
  gboolean prefer_above;
  gboolean has_grab;
  gboolean has_gtk_grab;
  int parent_slot;
  int64_t owner_view_id;
  GtkWindow* owner_window;
  double anchor_left;
  double anchor_top;
  double anchor_right;
  double anchor_bottom;
  double width;
  double height;
  double margin_left;
  double margin_top;
  double margin_right;
  double margin_bottom;
  int placed_x;
  int placed_y;
  int placed_w;
  int placed_h;
  gboolean hiding_internally;
  gboolean suppressing_unmap;
};

struct LinuxPopupPlaced {
  int x;
  int y;
  int w;
  int h;
  double max_content_h;
  bool flipped_above;
  bool flipped_left;
};

static int clamp_int_range(int val, int lo, int hi) {
  if (hi < lo) {
    return lo;
  }
  return std::max(lo, std::min(hi, val));
}

static double clamp_margin_linux(double v) {
  if (!std::isfinite(v) || v <= 0.0) {
    return 0.0;
  }
  return v > 500.0 ? 500.0 : v;
}

static double clamp_coord_linux(double v, double fallback) {
  constexpr double kMaxCoord = 1000000.0;
  if (!std::isfinite(v)) {
    v = fallback;
  }
  return std::max(-kMaxCoord, std::min(kMaxCoord, v));
}

static LinuxPopupPlaced place_popup_linux(double al, double at, double ar,
                                          double ab, double content_w,
                                          double content_h, double ml,
                                          double mt, double mr, double mb,
                                          bool prefer_above, bool is_submenu,
                                          const GdkRectangle& work) {
  const double cw = (!std::isfinite(content_w) || content_w < 1.0)
                        ? 1.0
                        : (content_w > 10000.0 ? 10000.0 : content_w);
  const double ch = (!std::isfinite(content_h) || content_h < 1.0)
                        ? 1.0
                        : (content_h > 10000.0 ? 10000.0 : content_h);
  const int pm_l = static_cast<int>(std::floor(clamp_margin_linux(ml) + 0.5));
  const int pm_t = static_cast<int>(std::floor(clamp_margin_linux(mt) + 0.5));
  const int pm_r = static_cast<int>(std::floor(clamp_margin_linux(mr) + 0.5));
  const int pm_b = static_cast<int>(std::floor(clamp_margin_linux(mb) + 0.5));

  const int work_l = work.x;
  const int work_t = work.y;
  const int work_w = std::max(1, work.width);
  const int work_h = std::max(1, work.height);
  const int work_r = work_l + work_w;
  const int work_b = work_t + work_h;

  const double safe_al = clamp_coord_linux(al, static_cast<double>(work_l));
  const double safe_at = clamp_coord_linux(at, static_cast<double>(work_t));
  const double safe_ar = clamp_coord_linux(ar, safe_al);
  const double safe_ab = clamp_coord_linux(ab, safe_at);

  const int req_w = std::max(1, static_cast<int>(std::ceil(cw)));
  const int req_h = std::max(1, static_cast<int>(std::ceil(ch)));

  int vis_h = 1;
  int vis_y = work_t;
  bool flipped_above = false;

  if (!is_submenu) {
    const double gap_px = 2.0;
    const double min_h_px = 60.0;
    const double room_below = static_cast<double>(work_b) - safe_ab - gap_px;
    const double room_above = safe_at - static_cast<double>(work_t) - gap_px;
    const bool above =
        (prefer_above && (room_above >= min_h_px || room_above > room_below)) ||
        (!prefer_above && ch > room_below && room_above > room_below);
    flipped_above = above;

    const double chosen_room = above ? room_above : room_below;
    const double raw_h =
        std::min(static_cast<double>(req_h), std::max(min_h_px, chosen_room));
    vis_h = clamp_int_range(static_cast<int>(std::floor(raw_h)), 1, work_h);

    const double raw_y =
        above ? (safe_at - gap_px - vis_h) : (safe_ab + gap_px);
    vis_y = clamp_int_range(static_cast<int>(std::floor(raw_y + 0.5)), work_t,
                            work_b - vis_h);
  } else {
    vis_h = clamp_int_range(req_h, 1, work_h);
    vis_y = clamp_int_range(static_cast<int>(std::floor(safe_at + 0.5)), work_t,
                            work_b - vis_h);
  }

  const int vis_w = clamp_int_range(req_w, 1, work_w);
  int vis_x = work_l;
  bool flipped_left = false;

  if (!is_submenu) {
    vis_x = clamp_int_range(static_cast<int>(std::floor(safe_al + 0.5)), work_l,
                            work_r - vis_w);
  } else {
    const int64_t right_x = static_cast<int64_t>(std::floor(safe_ar + 0.5));
    const int64_t left_x =
        static_cast<int64_t>(std::floor(safe_al + 0.5)) -
        static_cast<int64_t>(vis_w);
    const int64_t work_l_64 = static_cast<int64_t>(work_l);
    const int64_t work_r_64 = static_cast<int64_t>(work_r);
    const int64_t max_x_64 = work_r_64 - static_cast<int64_t>(vis_w);
    if (right_x + static_cast<int64_t>(vis_w) > work_r_64 &&
        left_x >= work_l_64) {
      vis_x = static_cast<int>(
          std::max(work_l_64, std::min(max_x_64, left_x)));
      flipped_left = true;
    } else {
      vis_x = static_cast<int>(
          std::max(work_l_64, std::min(max_x_64, right_x)));
    }
  }

  LinuxPopupPlaced out{};
  out.x = vis_x - pm_l;
  out.y = vis_y - pm_t;
  out.w = vis_w + pm_l + pm_r;
  out.h = vis_h + pm_t + pm_b;
  out.max_content_h = static_cast<double>(vis_h);
  out.flipped_above = flipped_above;
  out.flipped_left = flipped_left;
  return out;
}

static RunnerWindow* find_runner_window_by_view_id(MyApplication* app,
                                                   int64_t view_id) {
  if (app == nullptr) {
    return nullptr;
  }
  if (app->main_win != nullptr &&
      (view_id == 0 || app->main_win->view_id == view_id)) {
    return app->main_win;
  }
  if (app->views != nullptr) {
    for (RunnerWindow* w : *app->views) {
      if (w->view_id == view_id) {
        return w;
      }
    }
  }
  return nullptr;
}

static void add_popup_gtk_grab(PopupSlot* ps) {
  if (ps == nullptr || ps->window == nullptr || ps->has_gtk_grab) {
    return;
  }
  gtk_grab_add(GTK_WIDGET(ps->window));
  ps->has_gtk_grab = TRUE;
}

static void remove_popup_gtk_grab(PopupSlot* ps) {
  if (ps == nullptr || !ps->has_gtk_grab) {
    return;
  }
  ps->has_gtk_grab = FALSE;
  if (ps->window != nullptr) {
    gtk_grab_remove(GTK_WIDGET(ps->window));
  }
}

static void release_popup_grab(PopupSlot* ps) {
  if (ps == nullptr || !ps->has_grab) {
    return;
  }
  ps->has_grab = FALSE;
  if (ps->window != nullptr) {
    GdkDisplay* dpy = gtk_widget_get_display(GTK_WIDGET(ps->window));
    GdkSeat* seat =
        dpy != nullptr ? gdk_display_get_default_seat(dpy) : nullptr;
    if (seat != nullptr) {
      gdk_seat_ungrab(seat);
    }
  }
}

static void acquire_popup_x11_grab(PopupSlot* ps) {
  if (ps == nullptr || ps->window == nullptr || !is_x11_window(ps->window) ||
      ps->has_grab) {
    return;
  }
  GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(ps->window));
  GdkDisplay* dpy = gtk_widget_get_display(GTK_WIDGET(ps->window));
  if (gdk_win == nullptr || dpy == nullptr) {
    return;
  }
  GdkSeat* seat = gdk_display_get_default_seat(dpy);
  if (seat == nullptr) {
    return;
  }
  const GdkGrabStatus status = gdk_seat_grab(
      seat, gdk_win, GDK_SEAT_CAPABILITY_ALL_POINTING, TRUE, nullptr, nullptr,
      nullptr, nullptr);
  ps->has_grab = (status == GDK_GRAB_SUCCESS) ? TRUE : FALSE;
}

static void update_popup_input_shape(PopupSlot* ps) {
  if (ps == nullptr || ps->window == nullptr) {
    return;
  }
  GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(ps->window));
  if (gdk_win == nullptr) {
    return;
  }
  const int pm_l =
      static_cast<int>(std::floor(clamp_margin_linux(ps->margin_left) + 0.5));
  const int pm_t =
      static_cast<int>(std::floor(clamp_margin_linux(ps->margin_top) + 0.5));
  const int pm_r =
      static_cast<int>(std::floor(clamp_margin_linux(ps->margin_right) + 0.5));
  const int pm_b =
      static_cast<int>(std::floor(clamp_margin_linux(ps->margin_bottom) + 0.5));
  if (pm_l == 0 && pm_t == 0 && pm_r == 0 && pm_b == 0) {
    gdk_window_input_shape_combine_region(gdk_win, nullptr, 0, 0);
    return;
  }
  const int vis_w = std::max(1, ps->placed_w - pm_l - pm_r);
  const int vis_h = std::max(1, ps->placed_h - pm_t - pm_b);
  cairo_rectangle_int_t rect = {pm_l, pm_t, vis_w, vis_h};
  cairo_region_t* region = cairo_region_create_rectangle(&rect);
  gdk_window_input_shape_combine_region(gdk_win, region, 0, 0);
  cairo_region_destroy(region);
}

static void emit_popup_dismissed(MyApplication* app, int slot,
                                 const char* reason) {
  if (app == nullptr || app->popup_channel == nullptr || reason == nullptr) {
    return;
  }
  g_autoptr(FlValue) map = fl_value_new_map();
  fl_value_set_string_take(map, "slot", fl_value_new_int(slot));
  fl_value_set_string_take(map, "reason", fl_value_new_string(reason));
  fl_method_channel_invoke_method(app->popup_channel, "dismissed", map, nullptr,
                                  nullptr, nullptr);
}

static void hide_popup_slot_internal(PopupSlot* ps) {
  if (ps == nullptr) {
    return;
  }
  // On Wayland, unmapping a parent xdg_popup while a child xdg_popup is still
  // mapped triggers fatal protocol error not_the_topmost_popup. Always hide
  // slot 1 before slot 0.
  if (ps->slot_index == 0 && ps->app != nullptr &&
      ps->app->popups[1] != nullptr) {
    PopupSlot* child = ps->app->popups[1];
    if (child->active ||
        (child->window != nullptr &&
         gtk_widget_get_mapped(GTK_WIDGET(child->window)))) {
      hide_popup_slot_internal(child);
    }
  }
  release_popup_grab(ps);
  remove_popup_gtk_grab(ps);
  ps->active = FALSE;
  ps->visible = FALSE;
  if (ps->window != nullptr &&
      gtk_widget_get_visible(GTK_WIDGET(ps->window))) {
    ps->hiding_internally = TRUE;
    gtk_widget_hide(GTK_WIDGET(ps->window));
    ps->hiding_internally = FALSE;
  }
}

static bool has_active_popup(MyApplication* app) {
  if (app == nullptr) {
    return false;
  }
  return (app->popups[0] != nullptr && app->popups[0]->active) ||
         (app->popups[1] != nullptr && app->popups[1]->active);
}

static bool has_active_focusable_popup(MyApplication* app) {
  if (app == nullptr) {
    return false;
  }
  for (int i = 0; i < 2; ++i) {
    if (app->popups[i] != nullptr && app->popups[i]->active &&
        app->popups[i]->focusable) {
      return true;
    }
  }
  return false;
}

static bool is_any_active_popup_window_active(MyApplication* app) {
  if (app == nullptr) {
    return false;
  }
  for (int i = 0; i < 2; ++i) {
    PopupSlot* ps = app->popups[i];
    if (ps != nullptr && ps->active && ps->window != nullptr &&
        gtk_window_is_active(ps->window)) {
      return true;
    }
  }
  return false;
}

static void dismiss_all_popups(MyApplication* app, const char* reason) {
  if (app == nullptr) {
    return;
  }
  const bool was_active = has_active_popup(app);
  hide_popup_slot_internal(app->popups[1]);
  hide_popup_slot_internal(app->popups[0]);
  if (was_active) {
    emit_popup_dismissed(app, -1, reason);
  }
}

static void dismiss_popup_slot(MyApplication* app, int slot,
                               const char* reason) {
  if (app == nullptr || slot < 0 || slot > 1 || app->popups[slot] == nullptr ||
      !app->popups[slot]->active) {
    return;
  }
  bool hid_both = false;
  if (slot == 0 && app->popups[1] != nullptr && app->popups[1]->active &&
      app->popups[1]->parent_slot == 0) {
    hide_popup_slot_internal(app->popups[1]);
    hid_both = true;
  }
  hide_popup_slot_internal(app->popups[slot]);
  emit_popup_dismissed(app, hid_both ? -1 : slot, reason);
}

static void dismiss_popups_for_owner(MyApplication* app, GtkWindow* owner,
                                     const char* reason) {
  if (app == nullptr || owner == nullptr) {
    return;
  }
  bool hid0 = false;
  bool hid1 = false;
  if (app->popups[1] != nullptr && app->popups[1]->active &&
      app->popups[1]->owner_window == owner) {
    hide_popup_slot_internal(app->popups[1]);
    hid1 = true;
  }
  if (app->popups[0] != nullptr && app->popups[0]->active &&
      app->popups[0]->owner_window == owner) {
    hide_popup_slot_internal(app->popups[0]);
    hid0 = true;
  }
  if (hid0 && hid1) {
    emit_popup_dismissed(app, -1, reason);
  } else if (hid0) {
    emit_popup_dismissed(app, 0, reason);
  } else if (hid1) {
    emit_popup_dismissed(app, 1, reason);
  }
}

static bool point_inside_popup_visible(PopupSlot* ps, gdouble x_root,
                                       gdouble y_root) {
  if (ps == nullptr || !ps->active || !ps->visible || ps->window == nullptr) {
    return false;
  }
  GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(ps->window));
  if (gdk_win == nullptr) {
    return false;
  }
  gint ox = 0;
  gint oy = 0;
  gdk_window_get_origin(gdk_win, &ox, &oy);
  const double ml = clamp_margin_linux(ps->margin_left);
  const double mt = clamp_margin_linux(ps->margin_top);
  const double mr = clamp_margin_linux(ps->margin_right);
  const double mb = clamp_margin_linux(ps->margin_bottom);
  const double left = static_cast<double>(ox) + ml;
  const double top = static_cast<double>(oy) + mt;
  const double right = static_cast<double>(ox + ps->placed_w) - mr;
  const double bottom = static_cast<double>(oy + ps->placed_h) - mb;
  return x_root >= left && x_root < right && y_root >= top && y_root < bottom;
}

static gboolean popup_button_press_cb(GtkWidget* /*widget*/,
                                      GdkEventButton* event,
                                      gpointer user_data) {
  auto* ps = static_cast<PopupSlot*>(user_data);
  if (ps == nullptr || ps->app == nullptr || event == nullptr) {
    return FALSE;
  }
  const bool any_grab =
      (ps->app->popups[0] != nullptr && ps->app->popups[0]->has_grab) ||
      (ps->app->popups[1] != nullptr && ps->app->popups[1]->has_grab);
  if (!any_grab) {
    return FALSE;
  }
  for (int i = 0; i < 2; ++i) {
    if (point_inside_popup_visible(ps->app->popups[i], event->x_root,
                                   event->y_root)) {
      return FALSE;
    }
  }
  dismiss_all_popups(ps->app, "outside");
  return TRUE;
}

static gboolean popup_focus_out_cb(GtkWidget* /*widget*/,
                                   GdkEventFocus* /*event*/,
                                   gpointer user_data) {
  auto* ps = static_cast<PopupSlot*>(user_data);
  if (ps == nullptr || ps->app == nullptr || !ps->active || !ps->visible ||
      !ps->focusable) {
    return FALSE;
  }
  const int other_idx = ps->slot_index == 0 ? 1 : 0;
  PopupSlot* other = ps->app->popups[other_idx];
  if (other != nullptr && other->active && other->visible &&
      other->window != nullptr && gtk_window_is_active(other->window)) {
    return FALSE;
  }
  dismiss_popup_slot(ps->app, ps->slot_index, "blur");
  return FALSE;
}

static gboolean popup_grab_broken_cb(GtkWidget* /*widget*/,
                                     GdkEventGrabBroken* event,
                                     gpointer user_data) {
  auto* ps = static_cast<PopupSlot*>(user_data);
  if (ps == nullptr) {
    return FALSE;
  }
  if (event != nullptr && event->grab_window != nullptr && ps->app != nullptr) {
    const int other_idx = ps->slot_index == 0 ? 1 : 0;
    PopupSlot* other = ps->app->popups[other_idx];
    if (other != nullptr && other->window != nullptr &&
        gtk_widget_get_window(GTK_WIDGET(other->window)) ==
            event->grab_window) {
      ps->has_grab = FALSE;
      return FALSE;
    }
  }
  ps->has_grab = FALSE;
  remove_popup_gtk_grab(ps);
  if (ps->app != nullptr && ps->active) {
    dismiss_all_popups(ps->app, "blur");
  }
  return FALSE;
}

static gboolean popup_key_press_cb(GtkWidget* /*widget*/, GdkEventKey* event,
                                   gpointer user_data) {
  auto* ps = static_cast<PopupSlot*>(user_data);
  if (ps == nullptr || ps->app == nullptr || event == nullptr || !ps->active) {
    return FALSE;
  }
  if (event->keyval == GDK_KEY_Escape) {
    dismiss_popup_slot(ps->app, ps->slot_index, "escape");
    return TRUE;
  }
  return FALSE;
}

static gboolean popup_unmap_cb(GtkWidget* /*widget*/, GdkEventAny* /*event*/,
                               gpointer user_data) {
  auto* ps = static_cast<PopupSlot*>(user_data);
  if (ps == nullptr) {
    return FALSE;
  }
  release_popup_grab(ps);
  remove_popup_gtk_grab(ps);
  if (ps->app == nullptr || ps->hiding_internally || ps->suppressing_unmap ||
      !ps->active || !ps->visible) {
    return FALSE;
  }
  dismiss_popup_slot(ps->app, ps->slot_index, "outside");
  return FALSE;
}

static void popup_hide_cb(GtkWidget* /*widget*/, gpointer user_data) {
  auto* ps = static_cast<PopupSlot*>(user_data);
  if (ps == nullptr) {
    return;
  }
  release_popup_grab(ps);
  remove_popup_gtk_grab(ps);
  if (ps->app == nullptr || ps->hiding_internally || ps->suppressing_unmap ||
      !ps->active || !ps->visible) {
    return;
  }
  dismiss_popup_slot(ps->app, ps->slot_index, "outside");
}

static void popup_destroy_cb(GtkWidget* /*widget*/, gpointer user_data) {
  auto* ps = static_cast<PopupSlot*>(user_data);
  if (ps == nullptr) {
    return;
  }
  release_popup_grab(ps);
  remove_popup_gtk_grab(ps);
  ps->window = nullptr;
  ps->view = nullptr;
  ps->active = FALSE;
  ps->visible = FALSE;
}

static PopupSlot* ensure_popup_slot(MyApplication* app, int slot) {
  if (app == nullptr || slot < 0 || slot > 1 || app->main_win == nullptr ||
      app->main_win->view == nullptr) {
    return nullptr;
  }
  if (app->popups[slot] != nullptr && app->popups[slot]->window != nullptr &&
      app->popups[slot]->view != nullptr) {
    return app->popups[slot];
  }
  GtkWindow* win = GTK_WINDOW(gtk_window_new(GTK_WINDOW_POPUP));
  GdkScreen* screen = gtk_window_get_screen(win);
  if (screen == nullptr || !gdk_screen_is_composited(screen)) {
    gtk_widget_destroy(GTK_WIDGET(win));
    return nullptr;
  }
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
  if (visual == nullptr) {
    gtk_widget_destroy(GTK_WIDGET(win));
    return nullptr;
  }
  gtk_widget_set_visual(GTK_WIDGET(win), visual);
  gtk_widget_set_app_paintable(GTK_WIDGET(win), TRUE);
  gtk_window_set_decorated(win, FALSE);
  gtk_window_set_resizable(win, FALSE);
  gtk_window_set_skip_taskbar_hint(win, TRUE);
  gtk_window_set_skip_pager_hint(win, TRUE);
  gtk_widget_add_events(GTK_WIDGET(win),
                        GDK_BUTTON_PRESS_MASK | GDK_FOCUS_CHANGE_MASK |
                            GDK_KEY_PRESS_MASK);

  FlEngine* engine = fl_view_get_engine(app->main_win->view);
  if (engine == nullptr) {
    gtk_widget_destroy(GTK_WIDGET(win));
    return nullptr;
  }
  FlView* pview = fl_view_new_for_engine(engine);
  if (pview == nullptr) {
    gtk_widget_destroy(GTK_WIDGET(win));
    return nullptr;
  }
  GdkRGBA transparent = {0.0, 0.0, 0.0, 0.0};
  fl_view_set_background_color(pview, &transparent);
  gtk_widget_show(GTK_WIDGET(pview));
  gtk_container_add(GTK_CONTAINER(win), GTK_WIDGET(pview));

  PopupSlot* ps = app->popups[slot];
  if (ps == nullptr) {
    ps = new PopupSlot();
    std::memset(ps, 0, sizeof(PopupSlot));
    app->popups[slot] = ps;
  }
  ps->app = app;
  ps->slot_index = slot;
  ps->window = win;
  ps->view = pview;
  ps->view_id = fl_view_get_id(pview);
  ps->parent_slot = -1;

  g_signal_connect(win, "button-press-event", G_CALLBACK(popup_button_press_cb),
                   ps);
  g_signal_connect(win, "focus-out-event", G_CALLBACK(popup_focus_out_cb), ps);
  g_signal_connect(win, "grab-broken-event", G_CALLBACK(popup_grab_broken_cb),
                   ps);
  g_signal_connect(win, "key-press-event", G_CALLBACK(popup_key_press_cb), ps);
  g_signal_connect(win, "unmap-event", G_CALLBACK(popup_unmap_cb), ps);
  g_signal_connect(win, "hide", G_CALLBACK(popup_hide_cb), ps);
  g_signal_connect(win, "destroy", G_CALLBACK(popup_destroy_cb), ps);

  gtk_widget_realize(GTK_WIDGET(win));
  return ps;
}

static bool position_popup_slot(PopupSlot* ps, GtkWindow* owner_win,
                                LinuxPopupPlaced* out_placed) {
  if (ps == nullptr || ps->window == nullptr || owner_win == nullptr) {
    return false;
  }
  MyApplication* app = ps->app;
  GtkWindow* parent_win = owner_win;
  if (ps->parent_slot == 0 && ps->slot_index == 1 && app->popups[0] != nullptr &&
      app->popups[0]->window != nullptr) {
    parent_win = app->popups[0]->window;
  }

  gtk_window_set_accept_focus(ps->window, ps->focusable);
  gtk_window_set_type_hint(ps->window, ps->is_submenu
                                           ? GDK_WINDOW_TYPE_HINT_POPUP_MENU
                                           : GDK_WINDOW_TYPE_HINT_DROPDOWN_MENU);

  GdkDisplay* dpy = gtk_widget_get_display(GTK_WIDGET(parent_win));
  GdkWindow* parent_gdk = gtk_widget_get_window(GTK_WIDGET(parent_win));

  if (is_x11_window(parent_win)) {
    gint ox = 0;
    gint oy = 0;
    if (parent_gdk != nullptr) {
      gdk_window_get_origin(parent_gdk, &ox, &oy);
    } else {
      gtk_window_get_position(parent_win, &ox, &oy);
    }
    const double safe_al = clamp_coord_linux(ps->anchor_left, 0.0);
    const double safe_at = clamp_coord_linux(ps->anchor_top, 0.0);
    const double safe_ar = clamp_coord_linux(ps->anchor_right, safe_al);
    const double safe_ab = clamp_coord_linux(ps->anchor_bottom, safe_at);
    const double screen_al = clamp_coord_linux(
        static_cast<double>(ox) + safe_al, static_cast<double>(ox));
    const double screen_at = clamp_coord_linux(
        static_cast<double>(oy) + safe_at, static_cast<double>(oy));
    const double screen_ar = clamp_coord_linux(
        static_cast<double>(ox) + safe_ar, screen_al);
    const double screen_ab = clamp_coord_linux(
        static_cast<double>(oy) + safe_ab, screen_at);

    GdkRectangle wa = {0, 0, 1920, 1080};
    if (dpy != nullptr) {
      GdkMonitor* mon = gdk_display_get_monitor_at_point(
          dpy, static_cast<gint>(std::lround(screen_al)),
          static_cast<gint>(std::lround(screen_at)));
      if (mon == nullptr) {
        mon = gdk_display_get_primary_monitor(dpy);
      }
      if (mon == nullptr) {
        mon = gdk_display_get_monitor(dpy, 0);
      }
      if (mon != nullptr) {
        gdk_monitor_get_workarea(mon, &wa);
      }
    }

    const LinuxPopupPlaced placed = place_popup_linux(
        screen_al, screen_at, screen_ar, screen_ab, ps->width, ps->height,
        ps->margin_left, ps->margin_top, ps->margin_right, ps->margin_bottom,
        ps->prefer_above != FALSE, ps->is_submenu != FALSE, wa);

    ps->placed_x = placed.x;
    ps->placed_y = placed.y;
    ps->placed_w = placed.w;
    ps->placed_h = placed.h;

    gtk_window_set_transient_for(ps->window, parent_win);
    gtk_widget_set_size_request(GTK_WIDGET(ps->window), placed.w, placed.h);
    gtk_window_resize(ps->window, placed.w, placed.h);
    gtk_window_move(ps->window, placed.x, placed.y);
    update_popup_input_shape(ps);
    if (out_placed != nullptr) {
      *out_placed = placed;
    }
    return true;
  }

  // Wayland positioning via gdk_window_move_to_rect before gtk_widget_show.
  // Abort cleanly if the parent surface is not mapped (mapping an xdg_popup
  // against an unmapped parent triggers a compositor protocol error).
  if (!gtk_widget_get_mapped(GTK_WIDGET(parent_win))) {
    return false;
  }
  // Hide any child popup in slot 1 before unmapping/repositioning slot 0 to
  // avoid Wayland xdg_popup::not_the_topmost_popup protocol termination.
  if (ps->slot_index == 0 && app->popups[1] != nullptr) {
    const bool child_active = app->popups[1]->active != FALSE;
    const bool child_mapped =
        app->popups[1]->window != nullptr &&
        gtk_widget_get_mapped(GTK_WIDGET(app->popups[1]->window));
    if (child_active || child_mapped) {
      hide_popup_slot_internal(app->popups[1]);
      if (child_active) {
        emit_popup_dismissed(app, 1, "reposition");
      }
    }
  }
  const gboolean was_mapped = gtk_widget_get_mapped(GTK_WIDGET(ps->window));
  if (was_mapped) {
    release_popup_grab(ps);
    remove_popup_gtk_grab(ps);
    ps->suppressing_unmap = TRUE;
    gtk_widget_hide(GTK_WIDGET(ps->window));
    ps->suppressing_unmap = FALSE;
  }
  gtk_window_set_transient_for(ps->window, parent_win);

  GdkRectangle wa = {0, 0, 1920, 1080};
  if (dpy != nullptr) {
    GdkMonitor* mon = parent_gdk != nullptr
                          ? gdk_display_get_monitor_at_window(dpy, parent_gdk)
                          : nullptr;
    if (mon == nullptr) {
      mon = gdk_display_get_primary_monitor(dpy);
    }
    if (mon == nullptr) {
      mon = gdk_display_get_monitor(dpy, 0);
    }
    if (mon != nullptr) {
      gdk_monitor_get_workarea(mon, &wa);
    }
  }

  const int pm_l =
      static_cast<int>(std::floor(clamp_margin_linux(ps->margin_left) + 0.5));
  const int pm_t =
      static_cast<int>(std::floor(clamp_margin_linux(ps->margin_top) + 0.5));
  const int pm_r =
      static_cast<int>(std::floor(clamp_margin_linux(ps->margin_right) + 0.5));
  const int pm_b =
      static_cast<int>(std::floor(clamp_margin_linux(ps->margin_bottom) + 0.5));
  const int max_h = std::max(1, wa.height > 0 ? wa.height : 1080);
  const int max_w = std::max(1, wa.width > 0 ? wa.width : 1920);
  const double safe_w =
      (!std::isfinite(ps->width) || ps->width < 1.0)
          ? 1.0
          : (ps->width > 1000000.0 ? 1000000.0 : ps->width);
  const double safe_h =
      (!std::isfinite(ps->height) || ps->height < 1.0)
          ? 1.0
          : (ps->height > 1000000.0 ? 1000000.0 : ps->height);
  const int vis_w =
      clamp_int_range(static_cast<int>(std::ceil(safe_w)), 1, max_w);
  const int vis_h =
      clamp_int_range(static_cast<int>(std::ceil(safe_h)), 1, max_h);
  const int outer_w = vis_w + pm_l + pm_r;
  const int outer_h = vis_h + pm_t + pm_b;

  ps->placed_x = 0;
  ps->placed_y = 0;
  ps->placed_w = outer_w;
  ps->placed_h = outer_h;

  gtk_widget_set_size_request(GTK_WIDGET(ps->window), outer_w, outer_h);
  gtk_window_resize(ps->window, outer_w, outer_h);
  if (!gtk_widget_get_realized(GTK_WIDGET(ps->window))) {
    gtk_widget_realize(GTK_WIDGET(ps->window));
  }

  GdkWindow* popup_gdk = gtk_widget_get_window(GTK_WIDGET(ps->window));
  if (popup_gdk != nullptr) {
    const double safe_al = clamp_coord_linux(ps->anchor_left, 0.0);
    const double safe_at = clamp_coord_linux(ps->anchor_top, 0.0);
    const double safe_ar = clamp_coord_linux(ps->anchor_right, safe_al);
    const double safe_ab = clamp_coord_linux(ps->anchor_bottom, safe_at);
    const double anchor_w = clamp_coord_linux(safe_ar - safe_al, 1.0);
    const double anchor_h = clamp_coord_linux(safe_ab - safe_at, 1.0);
    GdkRectangle anchor_rect{};
    anchor_rect.x = static_cast<gint>(std::lround(safe_al));
    anchor_rect.y = static_cast<gint>(std::lround(safe_at));
    anchor_rect.width =
        std::max(1, static_cast<gint>(std::lround(anchor_w)));
    anchor_rect.height =
        std::max(1, static_cast<gint>(std::lround(anchor_h)));

    GdkGravity rect_anchor = GDK_GRAVITY_SOUTH_WEST;
    GdkGravity win_anchor = GDK_GRAVITY_NORTH_WEST;
    GdkAnchorHints hints = static_cast<GdkAnchorHints>(
        GDK_ANCHOR_FLIP_Y | GDK_ANCHOR_SLIDE_X | GDK_ANCHOR_RESIZE_Y);
    gint dx = -pm_l;
    gint dy = -pm_t + 2;

    if (ps->is_submenu) {
      rect_anchor = GDK_GRAVITY_NORTH_EAST;
      win_anchor = GDK_GRAVITY_NORTH_WEST;
      hints = static_cast<GdkAnchorHints>(
          GDK_ANCHOR_FLIP_X | GDK_ANCHOR_SLIDE_Y | GDK_ANCHOR_RESIZE_Y);
      dx = -pm_l;
      dy = -pm_t;
    } else if (ps->prefer_above) {
      rect_anchor = GDK_GRAVITY_NORTH_WEST;
      win_anchor = GDK_GRAVITY_SOUTH_WEST;
      dx = -pm_l;
      dy = pm_b - 2;
    }

    gdk_window_move_to_rect(popup_gdk, &anchor_rect, rect_anchor, win_anchor,
                            hints, dx, dy);
  }
  update_popup_input_shape(ps);

  if (out_placed != nullptr) {
    out_placed->x = 0;
    out_placed->y = 0;
    out_placed->w = outer_w;
    out_placed->h = outer_h;
    out_placed->max_content_h = static_cast<double>(vis_h);
    out_placed->flipped_above = (!ps->is_submenu && ps->prefer_above != FALSE);
    out_placed->flipped_left = false;
  }
  return true;
}

static FlValue* handle_open_popup(MyApplication* app, FlValue* args) {
  if (app == nullptr || env_is_zero("REHLSW_NATIVE_POPUPS") ||
      !can_create_secondary_gl_view(app)) {
    return fl_value_new_null();
  }
  int64_t slot_val = -1;
  if (!read_int(args, "slot", &slot_val) || slot_val < 0 || slot_val > 1) {
    return fl_value_new_null();
  }
  int64_t owner_view_id = 0;
  read_int(args, "ownerViewId", &owner_view_id);
  RunnerWindow* owner = find_runner_window_by_view_id(app, owner_view_id);
  if (owner == nullptr || owner->window == nullptr || !owner->composited) {
    return fl_value_new_null();
  }
  // Fall back to Flutter's in-window Overlay on Wayland by default so GTK3
  // xdg_popup mapping cannot fail and trap input.
  if (!is_x11_window(owner->window) &&
      !env_is_one("REHLSW_WAYLAND_NATIVE_POPUPS")) {
    return fl_value_new_null();
  }

  PopupSlot* ps = ensure_popup_slot(app, static_cast<int>(slot_val));
  if (ps == nullptr) {
    return fl_value_new_null();
  }

  int64_t parent_slot = -1;
  read_int(args, "parentSlot", &parent_slot);
  double anchor_left = 0.0;
  double anchor_top = 0.0;
  double anchor_right = 0.0;
  double anchor_bottom = 0.0;
  double width = 100.0;
  double height = 100.0;
  double ml = 0.0;
  double mt = 0.0;
  double mr = 0.0;
  double mb = 0.0;
  gboolean prefer_above = FALSE;
  gboolean is_submenu = FALSE;
  gboolean focusable = FALSE;

  read_double(args, "anchorLeft", &anchor_left);
  read_double(args, "anchorTop", &anchor_top);
  anchor_right = anchor_left;
  anchor_bottom = anchor_top;
  read_double(args, "anchorRight", &anchor_right);
  read_double(args, "anchorBottom", &anchor_bottom);
  read_double(args, "width", &width);
  read_double(args, "height", &height);
  read_double(args, "marginLeft", &ml);
  read_double(args, "marginTop", &mt);
  read_double(args, "marginRight", &mr);
  read_double(args, "marginBottom", &mb);
  read_bool(args, "preferAbove", &prefer_above);
  read_bool(args, "isSubmenu", &is_submenu);
  read_bool(args, "focusable", &focusable);

  if (slot_val == 0 && app->popups[1] != nullptr) {
    const bool child_active = app->popups[1]->active != FALSE;
    const bool child_mapped =
        app->popups[1]->window != nullptr &&
        gtk_widget_get_mapped(GTK_WIDGET(app->popups[1]->window));
    if (child_active || child_mapped) {
      hide_popup_slot_internal(app->popups[1]);
      if (child_active) {
        emit_popup_dismissed(app, 1, "reposition");
      }
    }
  }
  release_popup_grab(ps);
  remove_popup_gtk_grab(ps);
  ps->active = FALSE;
  ps->visible = FALSE;
  ps->owner_view_id = owner_view_id;
  ps->owner_window = owner->window;
  ps->parent_slot = static_cast<int>(parent_slot);
  ps->anchor_left = anchor_left;
  ps->anchor_top = anchor_top;
  ps->anchor_right = anchor_right;
  ps->anchor_bottom = anchor_bottom;
  ps->width = width;
  ps->height = height;
  ps->margin_left = ml;
  ps->margin_top = mt;
  ps->margin_right = mr;
  ps->margin_bottom = mb;
  ps->prefer_above = prefer_above;
  ps->is_submenu = is_submenu;
  ps->focusable = focusable;

  LinuxPopupPlaced placed{};
  if (!position_popup_slot(ps, owner->window, &placed)) {
    return fl_value_new_null();
  }
  ps->active = TRUE;
  ps->visible = FALSE;

  FlValue* res = fl_value_new_map();
  fl_value_set_string_take(res, "viewId", fl_value_new_int(ps->view_id));
  fl_value_set_string_take(res, "maxHeight",
                           fl_value_new_float(placed.max_content_h));
  fl_value_set_string_take(res, "flippedAbove",
                           fl_value_new_bool(placed.flipped_above ? TRUE : FALSE));
  fl_value_set_string_take(res, "flippedLeft",
                           fl_value_new_bool(placed.flipped_left ? TRUE : FALSE));
  return res;
}

static FlValue* handle_resize_popup(MyApplication* app, FlValue* args) {
  int64_t slot_val = -1;
  if (app == nullptr || !read_int(args, "slot", &slot_val) || slot_val < 0 ||
      slot_val > 1) {
    return fl_value_new_null();
  }
  PopupSlot* ps = app->popups[slot_val];
  if (ps == nullptr || !ps->active || ps->window == nullptr) {
    return fl_value_new_null();
  }
  RunnerWindow* owner = find_runner_window_by_view_id(app, ps->owner_view_id);
  if (owner == nullptr || owner->window == nullptr) {
    return fl_value_new_null();
  }
  read_double(args, "width", &ps->width);
  read_double(args, "height", &ps->height);
  read_double(args, "anchorLeft", &ps->anchor_left);
  read_double(args, "anchorTop", &ps->anchor_top);
  read_double(args, "anchorRight", &ps->anchor_right);
  read_double(args, "anchorBottom", &ps->anchor_bottom);

  const gboolean was_visible = ps->visible;
  const bool wayland = !is_x11_window(owner->window);
  LinuxPopupPlaced placed{};
  if (!position_popup_slot(ps, owner->window, &placed)) {
    hide_popup_slot_internal(ps);
    emit_popup_dismissed(app, ps->slot_index, "ownerClosed");
    return fl_value_new_null();
  }
  if (wayland && was_visible) {
    gtk_widget_show(GTK_WIDGET(ps->window));
    add_popup_gtk_grab(ps);
    if (ps->focusable && ps->view != nullptr) {
      gtk_window_present(ps->window);
      gtk_widget_grab_focus(GTK_WIDGET(ps->view));
    }
    ps->visible = TRUE;
  }

  FlValue* res = fl_value_new_map();
  fl_value_set_string_take(res, "maxHeight",
                           fl_value_new_float(placed.max_content_h));
  fl_value_set_string_take(res, "flippedAbove",
                           fl_value_new_bool(placed.flipped_above ? TRUE : FALSE));
  fl_value_set_string_take(res, "flippedLeft",
                           fl_value_new_bool(placed.flipped_left ? TRUE : FALSE));
  return res;
}

static void handle_reveal_popup(MyApplication* app, FlValue* args) {
  int64_t slot_val = -1;
  if (app == nullptr || !read_int(args, "slot", &slot_val) || slot_val < 0 ||
      slot_val > 1) {
    return;
  }
  PopupSlot* ps = app->popups[slot_val];
  if (ps == nullptr || !ps->active || ps->window == nullptr) {
    return;
  }
  if (!is_x11_window(ps->window)) {
    GtkWindow* parent_win = ps->owner_window;
    if (ps->parent_slot == 0 && ps->slot_index == 1 &&
        app->popups[0] != nullptr && app->popups[0]->window != nullptr) {
      parent_win = app->popups[0]->window;
    }
    if (parent_win == nullptr ||
        !gtk_widget_get_mapped(GTK_WIDGET(parent_win))) {
      dismiss_popup_slot(app, ps->slot_index, "ownerClosed");
      return;
    }
  }
  gtk_widget_show(GTK_WIDGET(ps->window));
  add_popup_gtk_grab(ps);
  if (is_x11_window(ps->window)) {
    gtk_window_move(ps->window, ps->placed_x, ps->placed_y);
  }
  if (ps->focusable && ps->view != nullptr) {
    gtk_window_present(ps->window);
    gtk_widget_grab_focus(GTK_WIDGET(ps->view));
  }
  ps->visible = TRUE;
  if (is_x11_window(ps->window)) {
    const bool any_grab =
        (app->popups[0] != nullptr && app->popups[0]->has_grab) ||
        (app->popups[1] != nullptr && app->popups[1]->has_grab);
    if (!any_grab) {
      acquire_popup_x11_grab(ps);
    }
  }
}

static void handle_hide_popup(MyApplication* app, FlValue* args) {
  int64_t slot_val = -1;
  if (app == nullptr) {
    return;
  }
  read_int(args, "slot", &slot_val);
  if (slot_val < 0) {
    hide_popup_slot_internal(app->popups[1]);
    hide_popup_slot_internal(app->popups[0]);
  } else if (slot_val <= 1) {
    if (slot_val == 0 && app->popups[1] != nullptr && app->popups[1]->active &&
        app->popups[1]->parent_slot == 0) {
      hide_popup_slot_internal(app->popups[1]);
    }
    hide_popup_slot_internal(app->popups[slot_val]);
  }
}

static void popup_method_call_cb(FlMethodChannel* /*channel*/,
                                 FlMethodCall* method_call,
                                 gpointer user_data) {
  auto* app = static_cast<MyApplication*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (strcmp(method, "openPopup") == 0) {
    g_autoptr(FlValue) res = handle_open_popup(app, args);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(res));
  } else if (strcmp(method, "resizePopup") == 0) {
    g_autoptr(FlValue) res = handle_resize_popup(app, args);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(res));
  } else if (strcmp(method, "revealPopup") == 0) {
    handle_reveal_popup(app, args);
    g_autoptr(FlValue) res = fl_value_new_null();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(res));
  } else if (strcmp(method, "hidePopup") == 0) {
    handle_hide_popup(app, args);
    g_autoptr(FlValue) res = fl_value_new_null();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(res));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to send response on rehlsw/popup: %s", error->message);
  }
}

static void setup_popup_channel(MyApplication* app, FlEngine* engine) {
  if (app == nullptr || engine == nullptr || app->popup_channel != nullptr) {
    return;
  }
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  app->popup_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(engine), "rehlsw/popup",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(app->popup_channel,
                                            popup_method_call_cb, app, nullptr);
}

static void teardown_popups(MyApplication* app) {
  if (app == nullptr) {
    return;
  }
  if (app->main_win != nullptr && app->main_win->focus_check_idle_id != 0) {
    g_source_remove(app->main_win->focus_check_idle_id);
    app->main_win->focus_check_idle_id = 0;
  }
  if (app->views != nullptr) {
    for (RunnerWindow* w : *app->views) {
      if (w != nullptr && w->focus_check_idle_id != 0) {
        g_source_remove(w->focus_check_idle_id);
        w->focus_check_idle_id = 0;
      }
    }
  }
  if (app->popup_channel != nullptr) {
    fl_method_channel_set_method_call_handler(app->popup_channel, nullptr,
                                              nullptr, nullptr);
    g_clear_object(&app->popup_channel);
  }
  for (int i = 1; i >= 0; --i) {
    PopupSlot* ps = app->popups[i];
    app->popups[i] = nullptr;
    if (ps == nullptr) {
      continue;
    }
    release_popup_grab(ps);
    remove_popup_gtk_grab(ps);
    ps->active = FALSE;
    ps->visible = FALSE;
    if (ps->window != nullptr) {
      ps->hiding_internally = TRUE;
      g_signal_handlers_disconnect_by_data(ps->window, ps);
      if (!gtk_widget_in_destruction(GTK_WIDGET(ps->window))) {
        gtk_widget_destroy(GTK_WIDGET(ps->window));
      }
      ps->window = nullptr;
      ps->view = nullptr;
    }
    delete ps;
  }
}

static void load_app_icon(MyApplication* app, GtkWindow* window) {
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe == nullptr) {
    return;
  }
  g_autofree gchar* dir = g_path_get_dirname(exe);
  g_autofree gchar* data_dir = g_build_filename(dir, "data", nullptr);
  g_autofree gchar* icon = g_build_filename(data_dir, "rehlsw.png", nullptr);
  if (g_file_test(icon, G_FILE_TEST_EXISTS)) {
    gtk_window_set_default_icon_from_file(icon, nullptr);
    if (window != nullptr) {
      gtk_window_set_icon_from_file(window, icon, nullptr);
    }
    setup_tray_icon(app, icon, data_dir);
  }
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  if (self->main_win != nullptr && self->main_win->window != nullptr) {
    show_main_window(self);
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  GdkScreen* screen = gtk_window_get_screen(window);
  gboolean composited = FALSE;
  if (screen != nullptr && gdk_screen_is_composited(screen)) {
    GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
    if (visual != nullptr) {
      gtk_widget_set_visual(GTK_WIDGET(window), visual);
      gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
      composited = TRUE;
    }
  }
  load_app_icon(self, window);
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_resizable(window, TRUE);

  // Choose a comfortable default size that leaves margin on 1280x800/1366x768 displays
  // so window managers do not auto-maximize the window at startup.
  gint def_w = 1080;
  gint def_h = 660;
  GdkDisplay* display = gdk_display_get_default();
  if (display != nullptr) {
    GdkMonitor* mon = gdk_display_get_primary_monitor(display);
    if (mon == nullptr) {
      mon = gdk_display_get_monitor(display, 0);
    }
    if (mon != nullptr) {
      GdkRectangle area{};
      gdk_monitor_get_workarea(mon, &area);
      if (area.width > 0 && area.height > 0) {
        def_w = std::min(area.width, std::min(def_w, std::max(320, area.width - 80)));
        def_h = std::min(area.height, std::min(def_h, std::max(240, area.height - 80)));
      }
    }
  }
  gtk_window_set_default_size(window, def_w, def_h);
  set_window_min_size(window, 760, 480);
  gtk_window_set_position(window, GTK_WIN_POS_CENTER);
  gtk_window_unmaximize(window);
  gtk_window_set_title(window, "reHLSW");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  // Fall back to Skia on older GPUs (GL/ES < 3.0 without framebuffer_blit,
  // such as Intel 965GM) where Impeller OpenGLESSDF causes heavy CPU load on
  // pointer movement. REHLSW_NO_IMPELLER=1 forces Skia; REHLSW_IMPELLER=1
  // forces Impeller for debugging.
  const bool gl_ok = can_create_secondary_gl_view(self);
  gboolean enable_impeller = gl_ok ? TRUE : FALSE;
  if (env_is_one("REHLSW_NO_IMPELLER")) {
    enable_impeller = FALSE;
  } else if (env_is_one("REHLSW_IMPELLER")) {
    enable_impeller = TRUE;
  }
  fl_dart_project_set_enable_impeller(project, enable_impeller);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color = {0.0, 0.0, 0.0, composited ? 0.0 : 1.0};
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  g_signal_connect_object(view, "first-frame", G_CALLBACK(first_frame_cb),
                          self, static_cast<GConnectFlags>(0));
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  self->main_win = attach_runner_window(self, window, view, "main", TRUE);
  self->main_win->min_w = 760;
  self->main_win->min_h = 480;
  setup_popup_channel(self, fl_view_get_engine(view));
  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  if (arguments != nullptr && *arguments != nullptr &&
      (*arguments)[0] != nullptr) {
    self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);
  } else {
    self->dart_entrypoint_arguments = nullptr;
  }

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  cancel_exit_fallback_timer(self);
  cancel_active_file_dialog(self);
  teardown_popups(self);
  teardown_tray_icon(self);
  close_all_children(self);
  if (self->views != nullptr) {
    delete self->views;
    self->views = nullptr;
  }
  if (self->tray_items != nullptr) {
    delete self->tray_items;
    self->tray_items = nullptr;
  }
  self->main_win = nullptr;
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  self->main_win = nullptr;
  self->views = new std::vector<RunnerWindow*>();
  self->multi_window_ok = -1;
  self->popup_channel = nullptr;
  self->popups[0] = nullptr;
  self->popups[1] = nullptr;
  self->tray_icon = nullptr;
  self->indicator_lib = nullptr;
  self->indicator = nullptr;
  self->indicator_set_status = nullptr;
  self->indicator_set_menu = nullptr;
  self->tray_menu = nullptr;
  self->tray_items = new std::vector<TrayItem>();
  self->start_hidden = FALSE;
  self->exit_requested = FALSE;
  self->exit_fallback_timer_id = 0;
  self->active_file_dialog = nullptr;
  self->active_file_dialog_owner = nullptr;
  self->active_file_dialog_call = nullptr;
  self->active_file_dialog_handler_id = 0;
}

MyApplication* my_application_new() {
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
