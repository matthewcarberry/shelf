import {useCallback, useEffect, useRef, useState} from 'react';
import {AppState} from 'react-native';
import {
  autoCheckDue,
  canInstallNow,
  checkForUpdate,
  clearPendingInstall,
  dismissVersion,
  dismissedVersion,
  downloadUpdate,
  installUpdate,
  installedVersion,
  pendingInstall,
  updatesSupported,
  type ReleaseUpdate,
} from './updates';

export type UpdateState =
  | {status: 'idle' | 'checking' | 'up-to-date'}
  | {status: 'available'; update: ReleaseUpdate}
  | {status: 'downloading'; update: ReleaseUpdate; progress: number}
  | {status: 'needs-permission'; update: ReleaseUpdate | null; version: string; path: string}
  | {status: 'installer-opened'; version: string; path: string}
  | {status: 'error'; message: string; update: ReleaseUpdate | null};

export type AppUpdate = {
  supported: boolean;
  currentVersion: string;
  state: UpdateState;
  /** True when the banner should show (an update the user hasn't put off, or one in progress). */
  prompt: boolean;
  check: () => void;
  start: () => void;
  later: () => void;
};

export function useAppUpdate(): AppUpdate {
  const supported = updatesSupported();
  const [state, setState] = useState<UpdateState>({status: 'idle'});
  const [dismissed, setDismissed] = useState<string | null>(null);
  const busy = useRef(false);
  const stateRef = useRef(state);
  stateRef.current = state;

  const install = useCallback(async (version: string, path: string, update: ReleaseUpdate | null) => {
    const result = await installUpdate(path);
    setState(result === 'needs-permission' ? {status: 'needs-permission', update, version, path} : {status: 'installer-opened', version, path});
  }, []);

  const check = useCallback(async (automatic = false) => {
    if (!supported || busy.current) return;
    if (automatic && !(await autoCheckDue())) return;
    busy.current = true;
    if (!automatic) setState({status: 'checking'});
    try {
      const update = await checkForUpdate();
      setState(update ? {status: 'available', update} : {status: 'up-to-date'});
    } catch (error) {
      if (!automatic) setState({status: 'error', message: error instanceof Error ? error.message : 'Could not check for updates.', update: null});
    } finally {
      busy.current = false;
    }
  }, [supported]);

  const start = useCallback(async () => {
    const current = stateRef.current;
    if (busy.current) return;
    busy.current = true;
    try {
      if (current.status === 'needs-permission' || current.status === 'installer-opened') {
        await install(current.version, current.path, current.status === 'needs-permission' ? current.update : null);
        return;
      }
      const update = current.status === 'available' || current.status === 'error' ? current.update : null;
      if (!update) return;
      setState({status: 'downloading', update, progress: 0});
      const path = await downloadUpdate(update, progress => setState({status: 'downloading', update, progress}));
      await install(update.version, path, update);
    } catch (error) {
      const update = 'update' in current ? current.update : null;
      setState({status: 'error', message: error instanceof Error ? error.message : 'The update failed.', update});
    } finally {
      busy.current = false;
    }
  }, [install]);

  const later = useCallback(() => {
    const current = stateRef.current;
    const version = current.status === 'available' || current.status === 'downloading' ? current.update.version
      : current.status === 'needs-permission' || current.status === 'installer-opened' ? current.version
      : current.status === 'error' ? current.update?.version : null;
    if (version) {
      setDismissed(version);
      dismissVersion(version).catch(() => undefined);
    }
    if (current.status === 'error') setState({status: 'idle'});
  }, []);

  // On launch and whenever Shelf comes back to the foreground: carry on with an update
  // that was waiting for the install permission, or check GitHub (at most hourly).
  useEffect(() => {
    if (!supported) return;
    dismissedVersion().then(setDismissed).catch(() => undefined);
    const resume = async () => {
      const pending = await pendingInstall().catch(() => null);
      const current = stateRef.current;
      if (pending && (current.status === 'needs-permission' || current.status === 'idle' || current.status === 'up-to-date')) {
        if (await canInstallNow()) {
          busy.current = true;
          try {
            await install(pending.version, pending.path, null);
          } catch (error) {
            setState({status: 'error', message: error instanceof Error ? error.message : 'The update failed.', update: null});
          } finally {
            busy.current = false;
          }
        } else if (current.status !== 'needs-permission') {
          setState({status: 'needs-permission', update: null, version: pending.version, path: pending.path});
        }
        return;
      }
      if (!pending && current.status === 'installer-opened') {
        await clearPendingInstall().catch(() => undefined);
      }
      check(true);
    };
    resume();
    const subscription = AppState.addEventListener('change', next => {
      if (next === 'active') resume();
    });
    return () => subscription.remove();
  }, [check, install, supported]);

  const version = state.status === 'available' || state.status === 'downloading' ? state.update.version
    : state.status === 'needs-permission' || state.status === 'installer-opened' ? state.version
    : state.status === 'error' ? state.update?.version || null : null;
  const prompt = supported && version !== null && (state.status === 'downloading' || state.status === 'needs-permission' || version !== dismissed);

  return {
    supported,
    currentVersion: installedVersion(),
    state,
    prompt,
    check: () => { check(false); },
    start: () => { start(); },
    later,
  };
}
