import { act, fireEvent, screen } from '@testing-library/react';
import { MemoryRouter, useNavigate } from 'react-router';
import { afterEach, expect, test, vi } from 'vitest';

import AppSidebar from '@/layouts/AppSidebar';
import { renderWithProviders } from './test-utils';

vi.mock('@/api/queries/useAllSettings', () => ({
  useAllSettings: () => ({ allSetting: {} }),
}));

afterEach(() => {
  localStorage.clear();
});

// rc-menu registers its items in a microtask after render; settle it inside act().
async function renderSidebar(initialEntries: string[] = ['/']) {
  let navFn: ReturnType<typeof useNavigate> | undefined;
  function NavProbe() {
    navFn = useNavigate();
    return null;
  }
  const view = renderWithProviders(
    <MemoryRouter initialEntries={initialEntries}>
      <NavProbe />
      <AppSidebar />
    </MemoryRouter>,
  );
  await act(async () => {});
  return { ...view, navigateTo: (to: string) => navFn!(to) };
}

function submenuTitle(root: ParentNode, key: string) {
  return root.querySelector(`.sider-nav .ant-menu-submenu-title[data-menu-id$="-${key}"]`);
}

test('keeps the desktop sidebar expanded without a pin toggle or stored preference', async () => {
  const view = await renderSidebar();
  const sidebar = view.container.querySelector('.ant-layout-sider');
  const sidebarRoot = view.container.querySelector('.ant-sidebar');

  expect(sidebar?.classList.contains('ant-layout-sider-collapsed')).toBe(false);
  expect(sidebarRoot?.textContent).toContain('x-l');
  expect(screen.queryByRole('button', { name: /pin sidebar/i })).toBeNull();
  expect(localStorage.getItem('sidebar-pinned')).toBeNull();

  fireEvent.mouseEnter(sidebarRoot!);
  fireEvent.mouseLeave(sidebarRoot!);
  expect(sidebar?.classList.contains('ant-layout-sider-collapsed')).toBe(false);
});

test('labels the palette shortcut with the modifier the platform actually uses', async () => {
  const view = await renderSidebar();
  const chip = view.container.querySelector('.sidebar-command-kbd');
  expect(chip?.textContent).toBe('CtrlK');
  expect(screen.getByRole('button', { name: '命令面板' })).toBeTruthy();
});

test('opens the mobile drawer from the left', async () => {
  await renderSidebar();
  fireEvent.click(screen.getByRole('button', { name: '打开菜单' }));
  await act(async () => {});

  expect(document.querySelector('.ant-drawer-left')).not.toBeNull();
});

test('allows collapsing the active settings submenu and keeps it collapsed across hash changes', async () => {
  const view = await renderSidebar(['/settings#general']);
  const settingsTitle = submenuTitle(view.container, '/settings')!;
  expect(settingsTitle.getAttribute('aria-expanded')).toBe('true');

  fireEvent.click(settingsTitle);
  await act(async () => {});
  expect(settingsTitle.getAttribute('aria-expanded')).toBe('false');

  // Same-page hash changes (e.g. from Command Palette) must not force the submenu open again.
  await act(async () => {
    view.navigateTo('/settings#security');
  });
  await act(async () => {});
  expect(settingsTitle.getAttribute('aria-expanded')).toBe('false');

  // Entering another submenu route auto-opens its submenu.
  await act(async () => {
    view.navigateTo('/xray#basic');
  });
  await act(async () => {});
  expect(submenuTitle(view.container, '/xray')?.getAttribute('aria-expanded')).toBe('true');
});

test('keeps the active submenu open across pointer movement', async () => {
  const view = await renderSidebar(['/settings#general']);
  const sidebarRoot = view.container.querySelector('.ant-sidebar')!;

  expect(submenuTitle(view.container, '/settings')?.getAttribute('aria-expanded')).toBe('true');
  fireEvent.mouseLeave(sidebarRoot);
  await act(async () => {});
  fireEvent.mouseEnter(sidebarRoot);
  await act(async () => {});
  expect(submenuTitle(view.container, '/settings')?.getAttribute('aria-expanded')).toBe('true');
});
