import { getModuleDir, spawnCommand } from './bridge.js';
import { showConfirm, showDialog } from './dialog.js';
import { t, tf } from './i18n.js';
import { openSubPage, type SubPageInputItem, type SubPageRadioItem } from './subpage.js';
import { showLoadingToast, showToast, updateToast } from './toast.js';
import { afterNextPaint, escapeHtml, shellEscape } from './utils.js';

const DEFAULT_PROFILE = 'default';
const PROFILE_NAME = /^[A-Za-z0-9_-]{1,32}$/;

interface TeesimProfile {
  keybox?: string;
  mode?: string;
  patchLevel?: Record<string, string>;
  osVersion?: string;
  verifiedBootHash?: string;
  autoIncludeNewApps?: boolean;
  apps?: string[];
}

type Profiles = Record<string, TeesimProfile>;

export interface TeesimProfilesContext {
  getProfile(): string;
  setProfile(name: string): void;
}

async function runScript(...args: string[]): Promise<string> {
  const script = `${getModuleDir()}/features/teesim_profiles.sh`;
  const { stdout, stderr, code } = await spawnCommand(`sh ${[script, ...args].map(shellEscape).join(' ')}`);
  if (code !== 0) throw new Error(stderr.trim());
  return stdout;
}

async function readProfiles(): Promise<Profiles> {
  const config = JSON.parse(await runScript('--get')) as { profiles?: Profiles };
  return { [DEFAULT_PROFILE]: {}, ...config.profiles };
}

function errorText(error: unknown): string {
  return (error instanceof Error && error.message) || t('simple_toast_error', 'Failed');
}

function showError(error: unknown): void {
  showToast(errorText(error), { icon: 'error', type: 'error', autoCloseDelay: 5000 });
}

async function runWithToast(task: () => Promise<void>, doneText: string): Promise<boolean> {
  const toast = showLoadingToast(t('common_loading', 'Loading...'));
  await afterNextPaint();
  try {
    await task();
    updateToast(toast, doneText, { icon: 'check_circle', type: 'success', autoCloseDelay: 2500 });
    return true;
  } catch (error) {
    updateToast(toast, errorText(error), { icon: 'error', type: 'error', autoCloseDelay: 5000 });
    return false;
  }
}

function settingsRow(variant: string, headline: string, supporting = '', icon = ''): HTMLElement {
  const row = document.createElement('sp-settings-row');
  row.setAttribute('variant', variant);
  row.setAttribute('headline', headline);
  if (supporting) row.setAttribute('supporting-text', supporting);
  if (icon) {
    const iconEl = document.createElement('md-icon');
    iconEl.setAttribute('slot', 'icon');
    iconEl.setAttribute('aria-hidden', 'true');
    iconEl.textContent = icon;
    row.append(iconEl);
  }
  return row;
}

function addFab(container: HTMLElement, id: string, icon: string, label: string) {
  const fab = document.createElement('md-fab') as HTMLElementTagNameMap['md-fab'] & { disabled?: boolean };
  fab.id = id;
  fab.className = 'subpage-fab';
  fab.setAttribute('variant', 'primary');
  fab.setAttribute('label', label);
  fab.innerHTML = `<md-icon slot="icon" aria-hidden="true">${icon}</md-icon>`;
  container.append(fab);
  return fab;
}

function modeLabel(mode: string | undefined): string {
  switch (mode ?? 'patch') {
    case 'patch': return t('ta_teesim_mode_patch', 'Patch');
    case 'generation': return t('ta_teesim_mode_generation', 'Generation');
    default: return mode!;
  }
}

function appCount(profile: TeesimProfile): string {
  return tf('ta_profile_app_count', 'Apps: {0}', profile.apps?.length ?? 0);
}

function askProfileName(profiles: Profiles, onName: (name: string) => void): void {
  const dialog = showDialog(
    escapeHtml(t('ta_profile_add', 'New profile')),
    `<md-outlined-text-field id="ta-profile-new-name" maxlength="32" autocapitalize="none" autocomplete="off"
      label="${escapeHtml(t('ta_profile_name', 'Profile name'))}"
      supporting-text="${escapeHtml(t('ta_profile_name_hint', 'Letters, digits, - and _'))}"
      error-text="${escapeHtml(t('ta_profile_name_invalid', 'Use an unused name with letters, digits, - and _'))}"></md-outlined-text-field>`,
    `<md-text-button id="ta-profile-cancel">${escapeHtml(t('dialog_cancel', 'Cancel'))}</md-text-button>
     <md-filled-button id="ta-profile-choose-apps">${escapeHtml(t('ta_profile_choose_apps', 'Choose apps'))}</md-filled-button>`,
  );
  const field = dialog.querySelector('#ta-profile-new-name') as HTMLElement & { value: string; error: boolean };

  dialog.querySelector('#ta-profile-cancel')!.addEventListener('click', () => dialog.close());
  dialog.querySelector('#ta-profile-choose-apps')!.addEventListener('click', () => {
    const name = field.value.trim();
    field.error = !PROFILE_NAME.test(name) || Object.hasOwn(profiles, name);
    if (field.error) return;
    // Back navigation only closes the dialog while it is still on screen.
    dialog.addEventListener('closed', () => onName(name));
    dialog.close();
  });
}

/** A closing subpage unlocks the home page's scrolling, but the app list still covers it. */
function keepAppListOpen(): void {
  window.isOverlayOpen = true;
  document.documentElement.style.overflow = 'hidden';
}

export async function openTeesimProfiles(ctx: TeesimProfilesContext): Promise<void> {
  let profiles: Profiles;
  try {
    profiles = await readProfiles();
  } catch (error) {
    showError(error);
    return;
  }

  let section: HTMLElement;

  const renderRows = () => {
    section.replaceChildren(...Object.entries(profiles).map(([id, profile]) => {
      const row = settingsRow('navigation', id, `${modeLabel(profile.mode)} · ${appCount(profile)}`);
      row.dataset.profile = id;
      row.addEventListener('sp-activate', () => void openProfileEditor(ctx, id, profile, reload));
      return row;
    }));
  };

  const reload = async () => {
    try {
      profiles = await readProfiles();
      renderRows();
    } catch (error) {
      showError(error);
    }
  };

  await openSubPage({
    id: 'teesim-profiles',
    title: t('ta_profiles', 'Profiles'),
    description: t('ta_profiles_desc', 'Each profile has its own apps, keybox and attested values.'),
    onClose: keepAppListOpen,
    groups: [{
      items: [{
        type: 'custom',
        render: container => {
          section = container.parentElement!;
          renderRows();
        },
      }],
    }],
    fab: (container, page) => {
      addFab(container, 'ta-profile-add', 'add', t('ta_profile_add', 'New profile')).addEventListener('click', () => {
        askProfileName(profiles, name => {
          ctx.setProfile(name);
          page.close();
        });
      });
    },
  });
}

async function openProfileEditor(
  ctx: TeesimProfilesContext,
  id: string,
  profile: TeesimProfile,
  reload: () => Promise<void>,
): Promise<void> {
  const isDefault = id === DEFAULT_PROFILE;
  const changes: TeesimProfile = {};
  let name = id;

  const textItem = (itemId: string, title: string, value: string, onChange: (value: string) => void,
    extra: Partial<SubPageInputItem> = {}): SubPageInputItem => ({
    type: 'input',
    id: itemId,
    title,
    value,
    onChange: input => onChange(input.trim()),
    inputType: 'text',
    layout: 'block',
    mono: true,
    autocapitalize: 'none',
    autocomplete: 'off',
    spellcheck: false,
    ...extra,
  });

  const patchItem = (part: string, title: string) =>
    textItem(`ta-profile-patch-${part}`, title, profile.patchLevel?.[part] ?? '', value => {
      changes.patchLevel = { ...profile.patchLevel, ...changes.patchLevel, [part]: value };
    }, { placeholder: 'YYYY-MM-05' });

  const modeItem = (mode: string): SubPageRadioItem => ({
    type: 'radio',
    id: `ta-profile-mode-${mode}`,
    name: 'teesim_profile_mode',
    value: mode,
    title: modeLabel(mode),
    selected: (profile.mode ?? 'patch') === mode,
    onSelect: () => { changes.mode = mode; },
  });

  const renderAppsRow = (container: HTMLElement) => {
    const row = settingsRow('navigation', t('ta_profile_apps', 'Apps'), appCount(profile));
    row.id = 'ta-profile-apps';
    row.addEventListener('sp-activate', () => {
      ctx.setProfile(id);
      history.go(-2);
    });
    container.replaceWith(row);
  };

  const renderAutoIncludeRow = (container: HTMLElement) => {
    const title = t('ta_profile_auto_include', 'Auto-include new apps');
    const row = settingsRow('toggle', title,
      t('ta_profile_auto_include_desc', 'Newly installed apps join this profile. Only one profile can use this.'));
    const toggle = document.createElement('md-switch') as HTMLElement & { selected: boolean };
    toggle.id = 'ta-profile-auto-include';
    toggle.setAttribute('slot', 'trailing');
    toggle.setAttribute('icons', '');
    toggle.setAttribute('aria-label', title);
    toggle.selected = profile.autoIncludeNewApps === true;
    toggle.addEventListener('change', () => { changes.autoIncludeNewApps = toggle.selected; });
    row.append(toggle);
    container.replaceWith(row);
  };

  const save = async () => {
    if (Object.keys(changes).length > 0) await runScript('--edit', id, JSON.stringify(changes));
    if (name !== id) await runScript('--rename', id, name);
  };

  const page = await openSubPage({
    id: 'teesim-profile-edit',
    title: id,
    onClose: keepAppListOpen,
    groups: [
      {
        items: [
          ...(isDefault ? [] : [
            textItem('ta-profile-name', t('ta_profile_name', 'Profile name'), id,
              value => { name = value; }, { maxLength: 32 }),
          ]),
          { type: 'custom', render: renderAppsRow },
          { type: 'custom', render: renderAutoIncludeRow },
          textItem('ta-profile-keybox', t('ta_profile_keybox', 'Keybox file'), profile.keybox ?? '',
            value => { changes.keybox = value; }, { placeholder: 'keybox.xml' }),
        ],
      },
      {
        title: t('ta_teesim_mode_title', 'Operation Mode'),
        items: [modeItem('patch'), modeItem('generation')],
      },
      {
        title: t('ta_profile_values', 'Attested values'),
        description: t('ta_profile_values_desc', 'Leave a field empty to let TEESimulator choose. Patch levels also accept today, system_property, harvested and no.'),
        items: [
          patchItem('system', t('ta_profile_patch_system', 'System patch level')),
          patchItem('vendor', t('ta_profile_patch_vendor', 'Vendor patch level')),
          patchItem('boot', t('ta_profile_patch_boot', 'Boot patch level')),
          textItem('ta-profile-os-version', t('omk_os_version', 'OS Version'), String(profile.osVersion ?? ''),
            value => { changes.osVersion = value; }, { placeholder: '16' }),
          textItem('ta-profile-boot-hash', t('ta_profile_boot_hash', 'Verified boot hash'), profile.verifiedBootHash ?? '',
            value => { changes.verifiedBootHash = value; }, { maxLength: 64 }),
        ],
      },
      ...(isDefault ? [] : [{
        items: [{
          type: 'custom' as const,
          render: (container: HTMLElement) => {
            const row = settingsRow('destructive', t('ta_profile_delete', 'Delete profile'), '', 'delete');
            row.id = 'ta-profile-delete';
            row.addEventListener('sp-activate', () => void confirmDelete());
            container.replaceWith(row);
          },
        }],
      }]),
    ],
    fab: container => {
      const fab = addFab(container, 'ta-profile-save', 'save', t('dialog_save', 'Save'));
      fab.addEventListener('click', async () => {
        if (fab.disabled) return;
        fab.disabled = true;
        const saved = await runWithToast(save, t('ta_profile_saved', 'Profile saved'));
        fab.disabled = false;
        if (!saved) return;
        if (name !== id && ctx.getProfile() === id) ctx.setProfile(name);
        page.close();
        await reload();
      });
    },
  });

  async function confirmDelete(): Promise<void> {
    const label = t('ta_profile_delete', 'Delete profile');
    const confirmed = await showConfirm(label,
      tf('ta_profile_delete_confirm', 'Delete {0}? Its apps will no longer be targeted.', id),
      { variant: 'danger', confirmLabel: label });
    if (!confirmed) return;
    if (!await runWithToast(async () => { await runScript('--delete', id); }, t('ta_profile_deleted', 'Profile deleted'))) return;
    if (ctx.getProfile() === id) ctx.setProfile(DEFAULT_PROFILE);
    page.close();
    await reload();
  }
}
