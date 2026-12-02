import { Platform } from 'react-native';

/**
 * Whether this platform's input draws block images (budops fork): `insertImage`,
 * `imageSources` and `onPressImage` do nothing where it is false. The web
 * entry exports its own (`true`); natively iOS and Android draw them.
 */
export const inputImagesSupported: boolean = Platform.OS === 'ios' || Platform.OS === 'android';
