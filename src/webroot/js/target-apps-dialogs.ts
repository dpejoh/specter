// Dialogs used by the App Targeting overlay. They take a context with the
// overlay state they mutate.
import { exec, getModuleDir } from './bridge.js';
import { cfgSet } from './cfg.js';
import { shellEscape } from './utils.js';
import { showToast } from './toast.js';
import { t } from './i18n.js';
import { openSubPage, type SubPageInstance } from './subpage.js';
import { openAppRegenerateDialog } from './app-list-dialogs.js';
import type { AppListEntry } from './app-list-model.js';

export interface TargetDialogsContext {
  apps: AppListEntry[];
  getDefaultMode(): string;
  setDefaultMode(m: string): void;
  applyFilters(): void;
  refreshApps(): Promise<void>;
  loading: HTMLElement;
  list: HTMLElement;
}

export function openModeSubpage(ctx: TargetDialogsContext): Promise<SubPageInstance> {
  const currentMode = ctx.getDefaultMode();

  return openSubPage({
    id: 'target-default-mode',
    title: t('ta_mode_settings', 'Default Mode'),
    description: t('ta_mode_desc', 'Controls the default mode suffix added to new app targets in Tricky Store'),
    onClose: () => {
      window.isOverlayOpen = true;
      document.documentElement.style.overflow = 'hidden';
    },
    groups: [
      {
        title: t('ta_mode_settings', 'Default Mode'),
        items: [
          {
            type: 'radio',
            id: 'ta-mode-radio-bare',
            name: 'target_default_mode',
            value: 'bare',
            title: t('ta_mode_bare', 'Auto'),
            description: t('ta_mode_bare_desc', 'Auto-detect based on device TEE support'),
            selected: currentMode === 'bare',
            onSelect: () => {
              ctx.setDefaultMode('bare');
              cfgSet('target_default_mode', 'bare');
              showToast(t('ta_default_saved', 'Default mode saved'), {
                icon: 'check_circle',
                type: 'success',
                autoCloseDelay: 2500,
              });
            },
          },
          {
            type: 'radio',
            id: 'ta-mode-radio-conditional',
            name: 'target_default_mode',
            value: 'conditional',
            title: t('ta_mode_conditional', 'Leaf'),
            description: t('ta_mode_conditional_desc', 'Patch leaf certificate from hardware TEE'),
            badge: '?',
            selected: currentMode === 'conditional',
            onSelect: () => {
              ctx.setDefaultMode('conditional');
              cfgSet('target_default_mode', 'conditional');
              showToast(t('ta_default_saved', 'Default mode saved'), {
                icon: 'check_circle',
                type: 'success',
                autoCloseDelay: 2500,
              });
            },
          },
          {
            type: 'radio',
            id: 'ta-mode-radio-force',
            name: 'target_default_mode',
            value: 'force',
            title: t('ta_mode_force', 'Gen'),
            description: t('ta_mode_force_desc', 'Generate certificate chain from keybox'),
            badge: '!',
            selected: currentMode === 'force',
            onSelect: () => {
              ctx.setDefaultMode('force');
              cfgSet('target_default_mode', 'force');
              showToast(t('ta_default_saved', 'Default mode saved'), {
                icon: 'check_circle',
                type: 'success',
                autoCloseDelay: 2500,
              });
            },
          },
        ],
      },
      {
        items: [
          {
            type: 'custom',
            id: 'ta-mode-override',
            render: (container) => {
              const row = document.createElement('sp-settings-row');
              row.id = 'ta-mode-override-row';
              row.setAttribute('variant', 'action');
              row.setAttribute('headline', t('ta_mode_override_label', 'Override existing'));
              row.setAttribute('supporting-text', t('ta_mode_override_desc', 'Apply this mode to all currently selected apps'));
              const icon = document.createElement('md-icon');
              icon.setAttribute('slot', 'icon');
              icon.setAttribute('aria-hidden', 'true');
              icon.textContent = 'compare_arrows';
              row.append(icon);

              const handleOverride = () => {
                const mode = ctx.getDefaultMode();
                let count = 0;
                for (const app of ctx.apps) {
                  if (app.state !== 'unchecked') {
                    app.state = mode;
                    count++;
                  }
                }
                if (count > 0) {
                  ctx.applyFilters();
                  showToast(
                    t('ta_mode_applied_both', 'Default saved, {count} apps overridden').replace('{count}', String(count)),
                    { icon: 'check_circle', type: 'success', autoCloseDelay: 2500 },
                  );
                } else {
                  showToast(t('ta_default_saved', 'Default mode saved'), {
                    icon: 'check_circle',
                    type: 'success',
                    autoCloseDelay: 2500,
                  });
                }
              };

              row.addEventListener('sp-activate', handleOverride);
              row.addEventListener('click', () => {
                if (!customElements.get('sp-settings-row')) {
                  handleOverride();
                }
              });

              container.replaceWith(row);
            },
          },
        ],
      },
    ],
  });
}

export const openModeDialog = openModeSubpage;

export function openRegenerateDialog(ctx: TargetDialogsContext) {
  openAppRegenerateDialog({
    confirmId: 'ta-regenerate-confirm',
    title: t('ta_regenerate', 'Regenerate'),
    body: t('ta_regenerate_confirm', 'This will re-scan all installed apps and fully rebuild target.txt. Custom per-app states will be overwritten. A backup will be saved.'),
    confirmLabel: t('ta_regenerate', 'Regenerate'),
    cancelLabel: t('dialog_cancel', 'Cancel'),
    successLabel: t('ta_regenerate_success', 'Target list regenerated'),
    loading: ctx.loading,
    list: ctx.list,
    run: async () => {
      await exec(`sh ${shellEscape(getModuleDir() + '/features/target.sh')}`);
    },
    refresh: ctx.refreshApps,
    logStart: '[TARGET] Regenerating target.txt from all apps...',
    logDone: '[TARGET] Regeneration complete',
    logFailed: '[TARGET] Regeneration failed',
  });
}

