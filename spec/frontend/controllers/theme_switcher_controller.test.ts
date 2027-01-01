import { afterEach, beforeEach, describe, expect, it, mock } from 'bun:test';
import { Application } from '@hotwired/stimulus';

const clearCache = mock();
mock.module('@hotwired/turbo', () => ({
  visit: mock(),
  cache: { clear: clearCache },
}));

const { default: ThemeSwitcherController } =
  await import('@/controllers/theme_switcher_controller');

describe('ThemeSwitcherController', () => {
  let application: Application;

  beforeEach(async () => {
    document.body.innerHTML = `
      <div data-controller="theme-switcher">
        ${['auto', 'light', 'dark']
          .map(
            (theme) =>
              `<button id="${theme}" data-action="click->theme-switcher#select" data-theme-switcher-theme-param="${theme}"></button>`,
          )
          .join('')}
      </div>`;
    application = Application.start();
    application.register('theme-switcher', ThemeSwitcherController);
    await Promise.resolve();
  });

  afterEach(() => {
    application.stop();
    delete document.documentElement.dataset.theme;
    document.cookie = 'preferences=; path=/; max-age=0';
  });

  it('applies and stores the chosen theme', () => {
    document.getElementById('dark')!.click();

    expect(document.documentElement.dataset.theme).toBe('helios-dark');
    expect(decodeURIComponent(document.cookie)).toContain('"theme":"dark"');
  });

  it('hands the choice back to the system', () => {
    document.getElementById('light')!.click();
    document.getElementById('auto')!.click();

    expect(document.documentElement.dataset.theme).toBeUndefined();
  });

  // Turbo does not carry the attribute of <html> over from the new page.
  it('takes over a theme that another tab has chosen', async () => {
    document.cookie = `preferences=${encodeURIComponent('{"theme":"dark"}')}; path=/`;

    const menu = document.querySelector('[data-controller]')!;
    menu.replaceWith(menu.cloneNode(true));
    await new Promise((resolve) => setTimeout(resolve, 0));

    expect(document.documentElement.dataset.theme).toBe('helios-dark');
  });

  it('drops the cached pages, which mark the previous choice', () => {
    clearCache.mockClear();
    document.getElementById('dark')!.click();

    expect(clearCache).toHaveBeenCalledTimes(1);
  });
});
