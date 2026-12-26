import { copyFile } from "node:fs/promises";

// gen/android is ignored and recreated by Tauri, including on release CI.
// Restore our native entry point after initialization and before local builds.
await copyFile(
  new URL("../src-tauri/android/MainActivity.kt", import.meta.url),
  new URL("../src-tauri/gen/android/app/src/main/java/com/kiharari/simplelive/MainActivity.kt", import.meta.url),
);
console.log("已同步 Android 沉浸模式 Activity。");
