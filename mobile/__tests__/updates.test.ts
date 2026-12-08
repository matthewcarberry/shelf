jest.mock('@react-native-async-storage/async-storage', () => ({getItem: jest.fn(), setItem: jest.fn(), removeItem: jest.fn()}));
jest.mock('react-native-fs', () => ({CachesDirectoryPath: '/cache'}));

import {compareVersions, releaseToUpdate} from '../src/updates';

describe('in-app updates', () => {
  it('compares release versions numerically', () => {
    expect(compareVersions('v0.1.10', '0.1.9')).toBe(1);
    expect(compareVersions('0.1.16', '0.1.16')).toBe(0);
    expect(compareVersions('0.1.16', '0.2.0')).toBe(-1);
    expect(compareVersions('1.0', '0.99.99')).toBe(1);
  });

  it('reads the APK and its checksum from a GitHub release', () => {
    const update = releaseToUpdate({
      tag_name: 'v0.1.17',
      html_url: 'https://github.com/matthewcarberry/shelf/releases/tag/v0.1.17',
      body: ' notes ',
      assets: [
        {name: 'notes.txt', browser_download_url: 'x', size: 1},
        {name: 'shelf-0.1.17.apk', browser_download_url: 'https://example/shelf-0.1.17.apk', size: 123, digest: 'sha256:' + 'AB'.repeat(32)},
      ],
    });
    expect(update.version).toBe('0.1.17');
    expect(update.notes).toBe('notes');
    expect(update.apk).toEqual({name: 'shelf-0.1.17.apk', url: 'https://example/shelf-0.1.17.apk', size: 123, sha256: 'ab'.repeat(32)});
  });

  it('notices a release whose APK is still being built', () => {
    expect(releaseToUpdate({tag_name: 'v0.1.17', html_url: '', assets: []}).apk).toBeNull();
  });
});
