import React from 'react';
import {Pressable, StyleSheet, Text, View} from 'react-native';
import {Download} from 'lucide-react-native';
import {colors} from '../theme';
import type {AppUpdate} from '../useAppUpdate';

/** What the update is doing, in words, plus the action button's label (if any). */
export function describeUpdate(app: AppUpdate): {title: string; detail: string; action: string | null} {
  const {state} = app;
  switch (state.status) {
    case 'checking':
      return {title: 'Checking for updates…', detail: `Version ${app.currentVersion}`, action: null};
    case 'up-to-date':
      return {title: 'Shelf is up to date', detail: `Version ${app.currentVersion}`, action: 'Check for updates'};
    case 'available':
      return state.update.apk
        ? {title: `Shelf ${state.update.version} is available`, detail: `You have ${app.currentVersion}. ${Math.round(state.update.apk.size / 1048576)} MB download.`, action: 'Update'}
        : {title: `Shelf ${state.update.version} is on its way`, detail: 'The Android app for this release is still being built. Check again in a few minutes.', action: 'Check for updates'};
    case 'downloading':
      return {title: `Downloading Shelf ${state.update.version}…`, detail: `${Math.round(state.progress * 100)}%`, action: null};
    case 'needs-permission':
      return {title: `Allow Shelf to install updates`, detail: `Turn on "Allow from this source", then come back to install ${state.version}.`, action: 'Allow'};
    case 'installer-opened':
      return {title: `Install Shelf ${state.version}`, detail: 'Confirm the update in the Android prompt. Shelf closes while it updates.', action: 'Install'};
    case 'error':
      return {title: 'Update failed', detail: state.message, action: state.update ? 'Retry' : 'Check for updates'};
    default:
      return {title: 'App updates', detail: `Version ${app.currentVersion}`, action: 'Check for updates'};
  }
}

export function runUpdateAction(app: AppUpdate) {
  const {state} = app;
  const canStart = (state.status === 'available' && state.update.apk) || state.status === 'needs-permission'
    || state.status === 'installer-opened' || (state.status === 'error' && state.update);
  if (canStart) app.start();
  else app.check();
}

export function UpdateBanner({app}: {app: AppUpdate}) {
  if (!app.prompt) return null;
  const {title, detail, action} = describeUpdate(app);
  const progress = app.state.status === 'downloading' ? app.state.progress : null;
  return (
    <View style={styles.banner}>
      <Download color={colors.pink} size={20} />
      <View style={styles.text}>
        <Text style={styles.title}>{title}</Text>
        <Text style={styles.detail} numberOfLines={2}>{detail}</Text>
        {progress !== null && <View style={styles.track}><View style={[styles.fill, {width: `${Math.round(progress * 100)}%`}]} /></View>}
      </View>
      {app.state.status !== 'downloading' && app.state.status !== 'needs-permission' && (
        <Pressable accessibilityRole="button" onPress={app.later} style={styles.later}><Text style={styles.laterText}>Later</Text></Pressable>
      )}
      {action && <Pressable accessibilityRole="button" onPress={() => runUpdateAction(app)} style={styles.action}><Text style={styles.actionText}>{action}</Text></Pressable>}
    </View>
  );
}

const styles = StyleSheet.create({
  banner: {flexDirection: 'row', alignItems: 'center', gap: 10, paddingHorizontal: 14, paddingVertical: 10, backgroundColor: colors.surfaceRaised, borderBottomWidth: StyleSheet.hairlineWidth, borderBottomColor: colors.border},
  text: {flex: 1, gap: 2},
  title: {color: colors.text, fontWeight: '800', fontSize: 14},
  detail: {color: colors.muted, fontSize: 12},
  track: {height: 4, borderRadius: 2, backgroundColor: colors.border, marginTop: 6, overflow: 'hidden'},
  fill: {height: 4, backgroundColor: colors.pink},
  later: {paddingHorizontal: 8, paddingVertical: 8},
  laterText: {color: colors.muted, fontWeight: '700'},
  action: {paddingHorizontal: 14, paddingVertical: 8, borderRadius: 8, backgroundColor: colors.pinkStrong},
  actionText: {color: '#fff', fontWeight: '800'},
});
