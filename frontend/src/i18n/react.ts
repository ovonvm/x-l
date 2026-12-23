import i18next from 'i18next';
import type { InterpolationOptions } from 'i18next';
import { initReactI18next } from 'react-i18next';

import zhCN from '../../../internal/web/translation/zh-CN.json';

// 面板仅提供简体中文。
export const INTERPOLATION: InterpolationOptions = {
  escapeValue: false,
  prefix: '{',
  suffix: '}',
  nestingPrefix: '\u0000',
};

export async function readyI18n() {
  await i18next.use(initReactI18next).init({
    lng: 'zh-CN',
    fallbackLng: 'zh-CN',
    resources: { 'zh-CN': { translation: zhCN } },
    interpolation: INTERPOLATION,
    returnNull: false,
  });
  document.documentElement.lang = 'zh-CN';
  return i18next;
}

