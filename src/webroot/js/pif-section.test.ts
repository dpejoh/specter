import { describe, expect, it, beforeEach, vi } from 'vitest'
import { readFileSync } from 'fs'
import { resolve } from 'path'

vi.mock('./modules.js', () => ({
  isAnyModuleInstalled: vi.fn(),
}))

import { isAnyModuleInstalled } from './modules.js'
import { updatePlayIntegritySectionVisibility } from './pif-section.js'

beforeEach(() => {
  vi.mocked(isAnyModuleInstalled).mockReset()
  document.body.innerHTML = `
    <sp-settings-section id="pif-tools-section" hidden></sp-settings-section>
  `
})

describe('updatePlayIntegritySectionVisibility', () => {
  it('shows the section when PIF is installed', async () => {
    vi.mocked(isAnyModuleInstalled).mockResolvedValue(true)
    await expect(updatePlayIntegritySectionVisibility()).resolves.toBe(true)
    expect(document.getElementById('pif-tools-section')?.hidden).toBe(false)
  })

  it('checks both the Fork and legacy module ids', async () => {
    vi.mocked(isAnyModuleInstalled).mockResolvedValue(true)
    await updatePlayIntegritySectionVisibility()
    expect(isAnyModuleInstalled).toHaveBeenCalledWith(['playintegrityfork', 'playintegrityfix'])
  })

  it('keeps the section hidden when PIF is absent', async () => {
    vi.mocked(isAnyModuleInstalled).mockResolvedValue(false)
    await expect(updatePlayIntegritySectionVisibility()).resolves.toBe(false)
    expect(document.getElementById('pif-tools-section')?.hidden).toBe(true)
  })

  it('keeps the section hidden when detection fails', async () => {
    vi.mocked(isAnyModuleInstalled).mockRejectedValue(new Error('no-bridge'))
    await expect(updatePlayIntegritySectionVisibility()).resolves.toBe(false)
    expect(document.getElementById('pif-tools-section')?.hidden).toBe(true)
  })
})

describe('Tools markup', () => {
  it('ships the Play Integrity section hidden by default', () => {
    const doc = new DOMParser().parseFromString(
      readFileSync(resolve(__dirname, '../index.html'), 'utf8'),
      'text/html'
    )
    expect(doc.getElementById('pif-tools-section')?.hasAttribute('hidden')).toBe(true)
  })
})
