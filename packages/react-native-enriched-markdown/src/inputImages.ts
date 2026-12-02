import { Platform } from 'react-native';

/**
 * Whether this platform's input draws block images (budops fork): `insertImage`,
 * `imageSources` and `onPressImage` do nothing where it is false. The web
 * entry exports its own (`true`); natively iOS draws them, Android not yet.
 */
export const inputImagesSupported: boolean = Platform.OS === 'ios';
