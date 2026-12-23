import { useTranslation } from 'react-i18next';
import { Button } from 'antd';
import {
  DesktopOutlined,
  MoonFilled,
  MoonOutlined,
  SunOutlined,
  WifiOutlined,
} from '@ant-design/icons';

import { pauseAnimationsUntilLeave, themeModeKey, useTheme } from '@/hooks/useTheme';

interface SubHeaderProps {
  title: string;
  sId: string;
  email: string;
}

export default function SubHeader({ title, sId, email }: SubHeaderProps) {
  const { t } = useTranslation();
  const { mode, isDark, isUltra, cycleTheme: advanceTheme } = useTheme();

  const cycleTheme = () => {
    pauseAnimationsUntilLeave('sub-theme-cycle');
    advanceTheme();
  };

  const themeIcon =
    mode === 'system' ? (
      <DesktopOutlined aria-hidden />
    ) : !isDark ? (
      <SunOutlined aria-hidden />
    ) : !isUltra ? (
      <MoonOutlined aria-hidden />
    ) : (
      <MoonFilled aria-hidden />
    );
  const themeLabel = `${t('menu.theme')}: ${t(themeModeKey(mode, isUltra))}`;
  const initial = Array.from(title)[0]?.toUpperCase();

  return (
    <header className="sub-header">
      <div className="sub-brand">
        <span className="sub-brand-mark" aria-hidden="true">
          {initial ?? <WifiOutlined aria-hidden />}
        </span>
        <div className="sub-brand-text">
          <div className="sub-brand-title" dir="auto">
            {title || t('subscription.title')}
          </div>
          <div className="sub-brand-id">
            <bdi>{email ? `${sId} - ${email}` : sId}</bdi>
          </div>
        </div>
      </div>
      <div className="sub-toolbar">
        <Button
          id="sub-theme-cycle"
          shape="circle"
          size="large"
          className="sub-toolbar-btn"
          aria-label={themeLabel}
          title={themeLabel}
          icon={themeIcon}
          onClick={cycleTheme}
        />
      </div>
    </header>
  );
}
