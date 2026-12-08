// In-app updates for the side-loaded Android app. Every Shelf release on GitHub carries a
// signed shelf-X.Y.Z.apk; the app checks the latest release, downloads that APK, checks
// it, and hands it to Android's installer, which asks the user to confirm the update.
import AsyncStorage from '@react-native-async-storage/async-storage';
import {NativeModules, Platform} from 'react-native';
import RNFS from 'react-native-fs';

export const RELEASES_URL = 'https://api.github.com/repos/matthewcarberry/shelf/releases/latest';
const PENDING_KEY = 'shelf.mobile.update.pending';
const LAST_CHECK_KEY = 'shelf.mobile.update.lastCheck';
const DISMISSED_KEY = 'shelf.mobile.update.dismissed';
const AUTO_CHECK_INTERVAL_MS = 60 * 60 * 1000;

type NativeUpdater = {
  packageName: string;
  versionName: string;
  versionCode: number;
  canInstallPackages(): Promise<boolean>;
  openInstallPermissionSettings(): Promise<void>;
  readApk(path: string): Promise<{packageName: string; versionName: string; versionCode: number}>;
  installApk(path: string): Promise<void>;
};

function native(): NativeUpdater | null {
  const module = Platform.OS === 'android' ? (NativeModules.ShelfUpdater as (NativeUpdater & {getConstants?: () => Partial<NativeUpdater>}) | undefined) : undefined;
  if (!module) return null;
  // Older bridges put constants on the module; the new architecture serves them from getConstants().
  const constants = typeof module.getConstants === 'function' ? module.getConstants() : {};
  return {
    packageName: module.packageName || constants.packageName || '',
    versionName: module.versionName || constants.versionName || '',
    versionCode: Number(module.versionCode ?? constants.versionCode ?? 0),
    canInstallPackages: () => module.canInstallPackages(),
    openInstallPermissionSettings: () => module.openInstallPermissionSettings(),
    readApk: path => module.readApk(path),
    installApk: path => module.installApk(path),
  };
}

export const updatesSupported = () => native() !== null;

/** The version of the installed app, such as "0.1.16". */
export function installedVersion(): string {
  return native()?.versionName || '';
}

export type ReleaseUpdate = {
  version: string;
  tag: string;
  pageUrl: string;
  notes: string;
  /** Missing while the release's APK is still being built (a few minutes after release). */
  apk: {name: string; url: string; size: number; sha256: string | null} | null;
};

type GitHubRelease = {
  tag_name: string;
  html_url: string;
  body?: string | null;
  draft?: boolean;
  prerelease?: boolean;
  assets?: {name: string; browser_download_url: string; size: number; digest?: string | null}[];
};

/** Compares dotted versions ("v0.1.10" > "0.1.9"); returns -1, 0 or 1. */
export function compareVersions(a: string, b: string): number {
  const parts = (value: string) => value.replace(/^v/i, '').split(/[.+-]/).map(part => parseInt(part, 10) || 0);
  const left = parts(a);
  const right = parts(b);
  for (let i = 0; i < Math.max(left.length, right.length); i += 1) {
    const diff = (left[i] || 0) - (right[i] || 0);
    if (diff) return diff > 0 ? 1 : -1;
  }
  return 0;
}

export function releaseToUpdate(release: GitHubRelease): ReleaseUpdate {
  const version = release.tag_name.replace(/^v/i, '');
  const asset = (release.assets || []).find(item => /\.apk$/i.test(item.name));
  const digest = asset?.digest?.match(/^sha256:([0-9a-f]{64})$/i);
  return {
    version,
    tag: release.tag_name,
    pageUrl: release.html_url,
    notes: (release.body || '').trim(),
    apk: asset ? {name: asset.name, url: asset.browser_download_url, size: asset.size, sha256: digest ? digest[1].toLowerCase() : null} : null,
  };
}

/** The latest release when it is newer than the installed app, otherwise null. */
export async function checkForUpdate(current = installedVersion()): Promise<ReleaseUpdate | null> {
  const response = await fetch(RELEASES_URL, {headers: {Accept: 'application/vnd.github+json'}});
  if (response.status === 403 || response.status === 429) {
    throw new Error('GitHub is limiting update checks right now. Try again in an hour.');
  }
  if (!response.ok) {
    throw new Error(`GitHub answered ${response.status} when checking for updates.`);
  }
  await AsyncStorage.setItem(LAST_CHECK_KEY, String(Date.now()));
  const update = releaseToUpdate((await response.json()) as GitHubRelease);
  return current && compareVersions(update.version, current) > 0 ? update : null;
}

export async function autoCheckDue(): Promise<boolean> {
  const last = Number(await AsyncStorage.getItem(LAST_CHECK_KEY)) || 0;
  return Date.now() - last > AUTO_CHECK_INTERVAL_MS;
}

export async function dismissedVersion(): Promise<string | null> {
  return AsyncStorage.getItem(DISMISSED_KEY);
}

export async function dismissVersion(version: string): Promise<void> {
  await AsyncStorage.setItem(DISMISSED_KEY, version);
}

type PendingInstall = {version: string; path: string};

/** Downloads and checks the release's APK; returns the file's path. */
export async function downloadUpdate(update: ReleaseUpdate, onProgress: (fraction: number) => void): Promise<string> {
  const updater = native();
  if (!updater) throw new Error('Updates are only available in the Android app.');
  if (!update.apk) throw new Error(`The app for Shelf ${update.version} is still being built. Try again in a few minutes.`);
  const directory = `${RNFS.CachesDirectoryPath}/updates`;
  if (await RNFS.exists(directory)) await RNFS.unlink(directory);
  await RNFS.mkdir(directory);
  const path = `${directory}/${update.apk.name.replace(/[^\w.-]/g, '_')}`;
  const total = update.apk.size;
  const result = await RNFS.downloadFile({
    fromUrl: update.apk.url,
    toFile: path,
    progressInterval: 250,
    progress: event => onProgress(Math.min(1, event.bytesWritten / (event.contentLength > 0 ? event.contentLength : total || 1))),
  }).promise;
  if (result.statusCode !== 200) {
    throw new Error(`The download failed (GitHub answered ${result.statusCode}).`);
  }
  const stat = await RNFS.stat(path);
  if (total && Number(stat.size) !== total) {
    throw new Error('The download was incomplete. Please try again.');
  }
  if (update.apk.sha256 && (await RNFS.hash(path, 'sha256')).toLowerCase() !== update.apk.sha256) {
    throw new Error('The downloaded file does not match the release. Please try again.');
  }
  const apk = await updater.readApk(path);
  if (apk.packageName !== updater.packageName) {
    throw new Error(`The release's app (${apk.packageName}) is not this app.`);
  }
  if (apk.versionCode < updater.versionCode) {
    throw new Error(`Shelf ${update.version} has an older build number than the installed app, so Android won't install it over this one.`);
  }
  await AsyncStorage.setItem(PENDING_KEY, JSON.stringify({version: update.version, path} satisfies PendingInstall));
  return path;
}

export type InstallResult = 'installer-opened' | 'needs-permission';

/**
 * Opens Android's update prompt for a downloaded APK. The first time, Android needs the
 * user to allow Shelf to install apps; then this opens that settings page instead, and
 * resumePendingInstall() carries on when the user comes back (Android may restart Shelf
 * after the permission changes, so the pending install is remembered).
 */
export async function installUpdate(path: string): Promise<InstallResult> {
  const updater = native();
  if (!updater) throw new Error('Updates are only available in the Android app.');
  if (!(await updater.canInstallPackages())) {
    await updater.openInstallPermissionSettings();
    return 'needs-permission';
  }
  await updater.installApk(path);
  return 'installer-opened';
}

/** A downloaded update waiting for the install permission, if it is still newer and on disk. */
export async function pendingInstall(): Promise<PendingInstall | null> {
  const raw = await AsyncStorage.getItem(PENDING_KEY);
  if (!raw) return null;
  try {
    const pending = JSON.parse(raw) as PendingInstall;
    if (compareVersions(pending.version, installedVersion()) > 0 && (await RNFS.exists(pending.path))) {
      return pending;
    }
  } catch {
    // Fall through and forget it.
  }
  await clearPendingInstall();
  return null;
}

export async function clearPendingInstall(): Promise<void> {
  await AsyncStorage.removeItem(PENDING_KEY);
  const directory = `${RNFS.CachesDirectoryPath}/updates`;
  if (await RNFS.exists(directory)) await RNFS.unlink(directory).catch(() => undefined);
}

export async function canInstallNow(): Promise<boolean> {
  return (await native()?.canInstallPackages()) ?? false;
}
