import {clampSpeed, previousAction, stepSpeed} from '../src/playbackSpeed';

jest.mock('@react-native-async-storage/async-storage', () => ({
  getItem: jest.fn(),
  setItem: jest.fn(),
}));

describe('playback speed', () => {
  it('keeps speed between 0.1x and 2x', () => {
    expect(clampSpeed(3)).toBe(2);
    expect(clampSpeed(0)).toBe(0.1);
    expect(clampSpeed(Number.NaN)).toBe(1);
    expect(clampSpeed(1.27)).toBe(1.25);
  });

  it('steps by 0.1 with the - and + buttons', () => {
    expect(stepSpeed(1, 1)).toBe(1.1);
    expect(stepSpeed(1.1, -1)).toBe(1);
    expect(stepSpeed(1.25, 1)).toBe(1.35);
    expect(stepSpeed(1.95, 1)).toBe(2);
    expect(stepSpeed(2, 1)).toBe(2);
    expect(stepSpeed(0.1, -1)).toBe(0.1);
    expect(stepSpeed(0.2, -1)).toBe(0.1);
  });
});

describe('previous track button', () => {
  it('restarts the track after the first 3 seconds', () => {
    expect(previousAction(3.5, 2)).toBe('restart');
    expect(previousAction(120, 1)).toBe('restart');
  });

  it('goes to the previous track within the first 3 seconds', () => {
    expect(previousAction(0, 2)).toBe('previous');
    expect(previousAction(2.9, 1)).toBe('previous');
    expect(previousAction(3, 1)).toBe('previous');
  });

  it('restarts the first track, which has nothing before it', () => {
    expect(previousAction(1, 0)).toBe('restart');
  });
});
