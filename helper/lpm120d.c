// Keeps the screen at 120 Hz while Apple's real Low Power Mode is on. Needs root. Leaves System Integrity Protection on.
// Low Power Mode is a number (0/1) stored under one notification name. Programs read it only when told "it changed".
//   1. hold back the display server's notifications   2. announce again: everyone else reads 1 and stays in Low Power Mode
//   3. set the number to 0, release the display server, it reads 0 and goes back to 120 Hz   4. set the number to 1, unannounced
// Full power for a chosen app: /usr/libexec/powerexperienced is what passes the number on to the chip. While Motion Saver posts FULL = 1,
// it is told 0 as well, so the chip limit lifts while everything else stays in Low Power Mode. It gets the news through launchd, which
// step 1 cannot hold back, so it is paused for that half second instead.
// Motion Saver asks for a mode by posting WANT with the value 1 off, 2 on battery only, 3 always. Nothing else is accepted, so the
// worst another program can do through it is flip Low Power Mode, which any user can already do in System Settings.
// Verbs: run (stay and re-apply when needed), once, restore, probe, find, version.
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#include <signal.h>
#include <time.h>
#include <notify.h>
#include <libproc.h>
#include <dispatch/dispatch.h>
#include <IOKit/IOMessage.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
// Private calls: if a macOS update removes them, the helper still starts and leaves plain Low Power Mode alone.
extern uint32_t notify_suspend_pid(pid_t) __attribute__((weak_import)); extern uint32_t notify_resume_pid(pid_t) __attribute__((weak_import));
#define VERSION "2"          // raise this when the helper changes, so Motion Saver offers the update
#define KEY "com.apple.system.lowpowermode"
#define PROBE "com.apple.system.local.motionsaver.probe"
#define REAPPLY "local.wehbe.motionsaver.reapply"
#define WANT "local.wehbe.motionsaver.want"
#define STATUS "local.wehbe.motionsaver.status"
#define FULL "local.wehbe.motionsaver.full"
static int token, status, full, broken; static double quiet; static dispatch_queue_t q;
static double now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e9; }
static void publish(int v) { if (status) { notify_set_state(status, v); notify_post(STATUS); } }   // 1 running, 2 display held at full refresh, 3 and full power
static void say(const char *s) { time_t t = time(NULL); char b[32]; strftime(b, 32, "%F %T", localtime(&t)); printf("%s %s\n", b, s); fflush(stdout); }
static uint64_t get(void) { uint64_t s = 0; notify_get_state(token, &s); return s; }
static pid_t chip(void) {
  pid_t p[8192]; int n = proc_listallpids(p, sizeof p); char path[PROC_PIDPATHINFO_MAXSIZE];
  for (int i = 0; i < n; i++) if (proc_pidpath(p[i], path, sizeof path) > 0 && !strcmp(path, "/usr/libexec/powerexperienced")) return p[i];
  return 0;
}
static pid_t display(void) {
  pid_t p[8192]; int n = proc_listallpids(p, sizeof p); char path[PROC_PIDPATHINFO_MAXSIZE];
  for (int i = 0; i < n; i++) if (proc_pidpath(p[i], path, sizeof path) > 0 && !strncmp(path, "/System/Library/PrivateFrameworks/SkyLight.framework/", 53) && strlen(path) > 13 && !strcmp(path + strlen(path) - 13, "/WindowServer")) return p[i];
  return 0;
}
static int real(void) {                       // what the power daemon itself says, independent of the number above
  FILE *f = popen("/usr/bin/pmset -g", "r"); char l[256]; int v = 0; if (!f) return -1;
  while (fgets(l, sizeof l, f)) { char *k = strstr(l, "lowpowermode"); if (k) v = atoi(k + 12); }
  return pclose(f) ? -1 : v;
}
static int hide(const char *key, int t, pid_t pid, pid_t paused) {
  int failed = paused && kill(paused, SIGSTOP);
  int k = getenv("LPM120_SLOW") ? 4 : 1;
  notify_suspend_pid(pid); notify_set_state(t, 1); notify_post(key); usleep(500000 * k);
  notify_set_state(t, 0); notify_resume_pid(pid); if (paused) kill(paused, SIGCONT); usleep(300000 * k); notify_set_state(t, 1);
  return failed;
}
static void settle(void) {                    // if the user switched modes during those 0.8 s, the power daemon's answer wins
  int r = real(); if (r >= 0 && (uint64_t)r != get()) { notify_set_state(token, r); quiet = 0; notify_post(KEY); say("corrected to the power daemon's setting"); }
}
static int apply(const char *why) {
  if (broken || !notify_suspend_pid || !notify_resume_pid) return 4;
  if (!get()) return 3;
  pid_t p = display(); if (!p) { say("no display server"); return 1; }
  pid_t c = full ? chip() : 0; int failed = hide(KEY, token, p, c) || (full && !c); quiet = now() + 0.5; publish(full && !failed ? 3 : 2);
  char b[160]; snprintf(b, 160, "display kept at full refresh%s (%s)", !full ? "" : failed ? ", full power NOT possible" : ", chip at full power", why); say(b); return 0;
}
static void later(double s, const char *why) { dispatch_after(dispatch_time(0, s * NSEC_PER_SEC), q, ^{ if (!apply(why)) dispatch_after(dispatch_time(0, NSEC_PER_SEC), q, ^{ settle(); }); }); }
static void watch(void) {                     // after a logout there is a new display server, which has read 1
  static int missing; pid_t p = display();
  if (!p) { missing = 1; dispatch_after(dispatch_time(0, 2 * NSEC_PER_SEC), q, ^{ watch(); }); return; }
  if (missing) { missing = 0; later(3, "display server appeared"); }
  dispatch_source_t s = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, p, DISPATCH_PROC_EXIT, q);
  dispatch_source_set_event_handler(s, ^{ dispatch_source_cancel(s); missing = 1; say("display server ended"); dispatch_after(dispatch_time(0, NSEC_PER_SEC), q, ^{ watch(); }); }); dispatch_resume(s);
}
static int probe(const char *me);
static io_connect_t power;
static void slept(void *c, io_service_t s, natural_t m, void *a) { if (m == kIOMessageCanSystemSleep || m == kIOMessageSystemWillSleep) IOAllowPowerChange(power, (long)a); else if (m == kIOMessageSystemHasPoweredOn) later(2, "wake"); }
static int run(const char *me) {
  if (lseek(1, 0, SEEK_END) > 200000) ftruncate(1, 0);
  for (int i = 0; (broken = probe(me)) && i < 3; i++) { fflush(stdout); sleep(4); }   // a busy startup can make one check fail
  fflush(stdout);
  if (broken) say("this macOS version behaves differently: leaving Low Power Mode as Apple made it (60 Hz)");
  q = dispatch_queue_create("lpm120", NULL); pid_t p = display(); if (p && notify_resume_pid) notify_resume_pid(p);   // clears a hold left by a crash
  if ((p = chip())) kill(p, SIGCONT);
  signal(SIGTERM, SIG_IGN); signal(SIGINT, SIG_IGN);
  for (int i = 0; i < 2; i++) { dispatch_source_t s = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, i ? SIGINT : SIGTERM, 0, q); dispatch_source_set_event_handler(s, ^{ publish(0); say("stopped"); exit(0); }); dispatch_resume(s); }
  static int t1, t2; static double last;
  notify_register_dispatch(KEY, &t1, q, ^(int t) { if (now() < quiet) return; if (get()) later(0.1, "Low Power Mode on"); else { publish(1); say("Low Power Mode off"); } });
  notify_register_dispatch(REAPPLY, &t2, q, ^(int t) { if (now() - last < 3) return; last = now(); later(0.5, "asked by Motion Saver"); });
  static int t3; notify_register_check(STATUS, &status); publish(1);
  // Any program can post these, so each is handled at most once every 2 seconds, with its latest value.
  static double wanted, fulled; static int wantSoon, fullSoon;
  notify_register_dispatch(WANT, &t3, q, ^(int t) {
    if (wantSoon) return; wantSoon = 1; double wait = wanted + 2 - now();
    dispatch_after(dispatch_time(0, (wait > 0 ? wait : 0) * NSEC_PER_SEC), q, ^{
      wantSoon = 0; wanted = now(); uint64_t w = 0; notify_get_state(t, &w); if (w < 1 || w > 3) return;
      int e = system(w == 1 ? "/usr/bin/pmset -a lowpowermode 0" : w == 2 ? "/usr/bin/pmset -b lowpowermode 1 -c lowpowermode 0" : "/usr/bin/pmset -a lowpowermode 1");
      char b[96]; snprintf(b, 96, "asked for %s%s", w == 1 ? "off" : w == 2 ? "on battery only" : "always", e ? " (pmset failed)" : ""); say(b);
    });
  });
  static int t4; uint64_t f = 0;
  notify_register_dispatch(FULL, &t4, q, ^(int t) {
    if (fullSoon) return; fullSoon = 1; double wait = fulled + 2 - now();
    dispatch_after(dispatch_time(0, (wait > 0 ? wait : 0) * NSEC_PER_SEC), q, ^{
      fullSoon = 0; uint64_t v = 0; notify_get_state(t, &v); if (!!v == full) return;
      fulled = now(); full = !!v; if (get()) later(0, full ? "a chosen app needs it" : "chosen app done");
    });
  });
  notify_get_state(t4, &f); full = !!f;
  IONotificationPortRef port; io_object_t n; power = IORegisterForSystemPower(NULL, &port, slept, &n); if (power) IONotificationPortSetDispatchQueue(port, q);
  say("started"); dispatch_async(q, ^{ watch(); }); later(0.1, "start"); dispatch_main();
}
static int child(void) { static int t; setvbuf(stdout, NULL, _IOLBF, 0); notify_register_dispatch(PROBE, &t, dispatch_get_global_queue(0, 0), ^(int k) { uint64_t s = 9; notify_get_state(k, &s); printf("%llu", s); fflush(stdout); }); sleep(3); return 0; }
static int probe(const char *me) {            // proves on a harmless name that the held program reads 0 while the number ends at 1
  if (!notify_suspend_pid || !notify_resume_pid) return 1;
  char cmd[PROC_PIDPATHINFO_MAXSIZE + 32]; snprintf(cmd, sizeof cmd, "exec '%s' child", me); FILE *f = popen(cmd, "r"); if (!f) return 1; usleep(700000);
  pid_t p[8192], c = 0; int n = proc_listallpids(p, sizeof p); struct proc_bsdinfo i; for (int k = 0; k < n; k++) if (proc_pidinfo(p[k], PROC_PIDTBSDINFO, 0, &i, sizeof i) > 0 && i.pbi_ppid == (uint32_t)getpid()) c = p[k];
  int t; uint64_t s = 9; notify_register_check(PROBE, &t); if (c) hide(PROBE, t, c, 0); notify_get_state(t, &s); char b[32] = {0}; fgets(b, 32, f); pclose(f);
  int ok = c && !strcmp(b, "0") && s == 1; printf("self-check %s: held program read \"%s\" (want 0), number is %llu (want 1)\n", ok ? "ok" : "FAILED", b, s); notify_set_state(t, 0); return !ok;
}
int main(int c, char **v) {
  const char *cmd = c > 1 ? v[1] : ""; char me[PROC_PIDPATHINFO_MAXSIZE]; proc_pidpath(getpid(), me, sizeof me);
  if (!strcmp(cmd, "child")) return child();
  if (!strcmp(cmd, "version")) { puts(VERSION); return 0; }
  if (!strcmp(cmd, "find")) { printf("display server %d, chip daemon %d, Low Power Mode %d\n", display(), chip(), real()); return !display(); }
  if (geteuid()) { fprintf(stderr, "needs root\n"); return 77; }
  if (!strcmp(cmd, "probe")) return probe(me);
  if (notify_register_check(KEY, &token)) return 1;
  if (!strcmp(cmd, "run")) return run(me);
  if (!strcmp(cmd, "once")) return apply("once");
  if (!strcmp(cmd, "restore")) { pid_t p = display(); if (p && notify_resume_pid) notify_resume_pid(p); if ((p = chip())) kill(p, SIGCONT); int r = real(); if (r >= 0) notify_set_state(token, r); notify_post(KEY); return 0; }
  fprintf(stderr, "usage: lpm120d run|once|restore|probe|find\n"); return 64;
}
