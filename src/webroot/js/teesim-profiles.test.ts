import { beforeEach, describe, expect, it, vi } from 'vitest';

const h = vi.hoisted(() => ({
  config: {} as unknown,
  failure: '',
  confirmed: true,
}));

const { spawnCommand, showToast, updateToast, showConfirm } = vi.hoisted(() => ({
  spawnCommand: vi.fn(async (cmd: string) => {
    if (h.failure) return { stdout: '', stderr: h.failure, code: 1 };
    return { stdout: cmd.includes('--get') ? JSON.stringify(h.config) : '', stderr: '', code: 0 };
  }),
  showToast: vi.fn(),
  updateToast: vi.fn(),
  showConfirm: vi.fn(async () => h.confirmed),
}));

vi.mock('./bridge.js', () => ({ spawnCommand, getModuleDir: () => '/mod' }));
vi.mock('./toast.js', () => ({ showToast, updateToast, showLoadingToast: () => document.createElement('div') }));
vi.mock('./i18n.js', () => ({
  t: (_key: string, fallback = '') => fallback,
  tf: (_key: string, fallback: string, ...args: unknown[]) => fallback.replace('{0}', String(args[0])),
  getTranslation: () => '',
}));
vi.mock('./dialog.js', () => ({
  showConfirm,
  showDialog: (_title: string, body: string, actions: string) => {
    const dialog = document.createElement('div');
    dialog.id = 'dialog';
    dialog.innerHTML = body + actions;
    document.body.append(dialog);
    return Object.assign(dialog, {
      close: () => setTimeout(() => {
        dialog.remove();
        dialog.dispatchEvent(new Event('closed'));
      }),
    });
  },
}));
vi.mock('./material-subpages.js', () => ({}));

import { openTeesimProfiles } from './teesim-profiles.js';

const query = <T extends HTMLElement = HTMLElement>(selector: string) => document.querySelector<T>(selector)!;
const activate = (selector: string) => query(selector).dispatchEvent(new Event('sp-activate'));
const scriptCalls = () => spawnCommand.mock.calls.map(([cmd]) => cmd).filter(cmd => !cmd.includes('--get'));
const script = (args: string) => `sh '/mod/features/teesim_profiles.sh' ${args}`;

function type(id: string, value: string): void {
  const field = query<HTMLInputElement>(`#${id}`);
  field.value = value;
  field.dispatchEvent(new Event('input', { bubbles: true }));
  field.dispatchEvent(new Event('change', { bubbles: true }));
}

describe('TEESimulator profiles', () => {
  let target: string;
  const ctx = {
    getProfile: () => target,
    setProfile: vi.fn((name: string) => { target = name; }),
  };

  async function openEditor(id: string): Promise<void> {
    await openTeesimProfiles(ctx);
    activate(`[data-profile="${id}"]`);
    await vi.waitFor(() => expect(query('#ta-profile-save')).not.toBeNull());
  }

  beforeEach(() => {
    document.body.innerHTML = '';
    vi.clearAllMocks();
    target = 'default';
    h.failure = '';
    h.confirmed = true;
    h.config = {
      profiles: {
        default: { keybox: 'keybox.xml', apps: ['com.a', 'com.b'] },
        bank: {
          keybox: 'bank.xml',
          mode: 'generation',
          patchLevel: { system: 'today', boot: 'no' },
          apps: ['com.bank'],
        },
      },
    };
  });

  it('lists every profile with its mode and app count', async () => {
    await openTeesimProfiles(ctx);
    const rows = [...document.querySelectorAll<HTMLElement>('[data-profile]')];
    expect(rows.map(row => [row.dataset.profile, row.getAttribute('supporting-text')])).toEqual([
      ['default', 'Patch · Apps: 2'],
      ['bank', 'Generation · Apps: 1'],
    ]);
  });

  it('shows the script error instead of opening the page', async () => {
    h.failure = 'config.json is not valid JSON';
    await openTeesimProfiles(ctx);
    expect(showToast).toHaveBeenCalledWith('config.json is not valid JSON', expect.objectContaining({ type: 'error' }));
    expect(query('[data-profile]')).toBeNull();
  });

  it('saves only the edited fields and keeps the other patch levels', async () => {
    await openEditor('bank');
    type('ta-profile-patch-vendor', ' 2026-12-05 ');
    type('ta-profile-os-version', '16');
    query('#ta-profile-save').click();

    await vi.waitFor(() => expect(scriptCalls()).toHaveLength(1));
    expect(scriptCalls()[0]).toBe(script(
      `'--edit' 'bank' '{"patchLevel":{"system":"today","boot":"no","vendor":"2026-12-05"},"osVersion":"16"}'`));
  });

  it('renames a profile and follows it when it is the targeted one', async () => {
    target = 'bank';
    await openEditor('bank');
    type('ta-profile-name', 'wallet');
    query('#ta-profile-save').click();

    await vi.waitFor(() => expect(ctx.setProfile).toHaveBeenCalledWith('wallet'));
    expect(scriptCalls()).toEqual([script(`'--rename' 'bank' 'wallet'`)]);
  });

  it('keeps the editor open when saving fails', async () => {
    await openEditor('bank');
    type('ta-profile-os-version', 'fifteen');
    h.failure = 'invalid OS version fifteen';
    query('#ta-profile-save').click();

    await vi.waitFor(() => {
      expect(updateToast).toHaveBeenCalledWith(expect.anything(), 'invalid OS version fifteen', expect.objectContaining({ type: 'error' }));
    });
    expect(query('#ta-profile-save')).not.toBeNull();
    expect(query<HTMLElement & { disabled: boolean }>('#ta-profile-save').disabled).toBe(false);
  });

  it('deletes a targeted profile after confirmation and returns to default', async () => {
    target = 'bank';
    await openEditor('bank');

    h.confirmed = false;
    activate('#ta-profile-delete');
    await vi.waitFor(() => expect(showConfirm).toHaveBeenCalledTimes(1));
    expect(scriptCalls()).toHaveLength(0);

    h.confirmed = true;
    activate('#ta-profile-delete');
    await vi.waitFor(() => expect(ctx.setProfile).toHaveBeenCalledWith('default'));
    expect(scriptCalls()).toEqual([script(`'--delete' 'bank'`)]);
  });

  it('offers no rename or delete for the default profile', async () => {
    await openEditor('default');
    expect(query('#ta-profile-name')).toBeNull();
    expect(query('#ta-profile-delete')).toBeNull();
  });

  it('targets a new profile only when its name is valid and unused', async () => {
    await openTeesimProfiles(ctx);
    query('#ta-profile-add').click();
    const field = query<HTMLInputElement & { error: boolean }>('#ta-profile-new-name');

    for (const name of ['', 'two words', 'bank']) {
      field.value = name;
      query('#ta-profile-choose-apps').click();
      expect(field.error).toBe(true);
    }
    expect(ctx.setProfile).not.toHaveBeenCalled();

    field.value = 'games';
    query('#ta-profile-choose-apps').click();
    expect(ctx.setProfile).not.toHaveBeenCalled();
    await vi.waitFor(() => expect(ctx.setProfile).toHaveBeenCalledWith('games'));
    expect(query('#dialog')).toBeNull();
  });
});
