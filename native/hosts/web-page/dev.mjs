// Only the loopback development server includes this module.
const ReloadMode = Object.freeze({live: "live", hot: "hot"});
const settings = document.querySelector('script[src="/__moxi/dev.mjs"]').dataset;
let revision = settings.revision;
async function check() {
  try {
    const response = await fetch("/__moxi/status", {cache: "no-store"});
    if (!response.ok) return;
    const build = await response.json();
    if (!build.revision || build.revision === revision) return;
    if (settings.mode === ReloadMode.live || build.shell !== settings.shell) {
      location.reload();
      return;
    }
    const {prepareHotReload} = await import("/native/hosts/web-page/mount.mjs");
    const swap = await prepareHotReload(build.revision);
    // Retry interrupted downloads. A refused migration needs a different build.
    revision = build.revision;
    swap();
  } catch (error) {
    console.warn("Moxi reload:", error);
  } finally {
    setTimeout(check, 400);
  }
}
check();
