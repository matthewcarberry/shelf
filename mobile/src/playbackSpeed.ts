import AsyncStorage from '@react-native-async-storage/async-storage';

// Playback speed runs from 0.1x to 2x. The slider moves in 0.05 steps; the - and +
// buttons beside it move by 0.1.
export const MIN_SPEED = 0.1;
export const MAX_SPEED = 2;
export const SPEED_STEP = 0.1;
export const DEFAULT_SPEED = 1;

// Previous track restarts the current track once it has played this long.
export const RESTART_TRACK_AFTER_SECONDS = 3;

export function clampSpeed(value: number): number {
  if (!Number.isFinite(value)) return DEFAULT_SPEED;
  const clamped = Math.min(MAX_SPEED, Math.max(MIN_SPEED, value));
  return Math.round(clamped * 20) / 20;
}

export function stepSpeed(value: number, direction: 1 | -1): number {
  return clampSpeed(Math.round((value + direction * SPEED_STEP) * 100) / 100);
}

// What the previous-track button should do at this point in the current track.
export function previousAction(positionSeconds: number, trackIndex: number): 'restart' | 'previous' {
  return positionSeconds > RESTART_TRACK_AFTER_SECONDS || trackIndex <= 0 ? 'restart' : 'previous';
}

// Each book keeps its own speed on this device. A book never listened to starts at 1x.
const key = (bookId: string) => `shelf-playback-speed:${bookId}`;

export async function loadBookSpeed(bookId: string): Promise<number> {
  try {
    const raw = await AsyncStorage.getItem(key(bookId));
    if (raw === null) return DEFAULT_SPEED;
    const stored = Number(raw);
    return stored >= MIN_SPEED && stored <= MAX_SPEED ? clampSpeed(stored) : DEFAULT_SPEED;
  } catch {
    return DEFAULT_SPEED;
  }
}

export async function saveBookSpeed(bookId: string, speed: number): Promise<void> {
  try {
    await AsyncStorage.setItem(key(bookId), String(clampSpeed(speed)));
  } catch {
    // Not being able to remember the speed shouldn't interrupt playback.
  }
}
