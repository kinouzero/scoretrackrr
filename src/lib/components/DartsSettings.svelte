<script lang="ts">
  import { onMount } from 'svelte';
  import { messages } from '#lib/i18n/index';
  import {
    dartsSoundEnabled,
    setDartsSoundEnabled,
    playDartsSound,
    unlockDartsAudio,
    stopDartsSound,
  } from '#lib/application/darts-audio';
  import {
    defaultFeedback,
    feedbackSettings,
    saveFeedback,
    type FeedbackSettings,
  } from '#lib/application/darts-preferences';
  import SettingToggle from './SettingToggle.svelte';
  import Icon from './Icon.svelte';

  let enabled = $state(true);
  let settings = $state.raw<FeedbackSettings>(defaultFeedback);
  let disposed = false;
  onMount(() => {
    enabled = dartsSoundEnabled();
    settings = feedbackSettings();
    return () => {
      disposed = true;
      stopDartsSound();
    };
  });

  function change(patch: Partial<FeedbackSettings>) {
    settings = { ...settings, ...patch };
    saveFeedback(settings);
  }

  async function preview() {
    await unlockDartsAudio();
    if (!disposed) playDartsSound({ sector: 20, multiplier: 3 }, 'hit');
  }
</script>

<section class="panel settings-panel" aria-labelledby="sound-title">
  <h2 id="sound-title"><Icon name="darts" />{messages.settings.soundTitle}</h2>
  <SettingToggle
    label={messages.settings.dartsSound}
    checked={enabled}
    onchange={(value) => {
      enabled = value;
      setDartsSoundEnabled(value);
    }}
  />
  {#if enabled}
    <div class="sound-style">
      <div class="filter-field">
        <label for="darts-sound">{messages.settings.soundStyle}</label>
        <select
          id="darts-sound"
          value={settings.sound}
          onchange={(e) =>
            change({ sound: e.currentTarget.value === 'classic' ? 'classic' : 'arcade' })}
        >
          <option value="arcade">{messages.settings.arcade}</option>
          <option value="classic">{messages.settings.classic}</option>
        </select>
      </div>
      <button class="button secondary" type="button" onclick={preview}
        ><Icon name="play" />{messages.settings.previewTriple}</button
      >
    </div>
    <SettingToggle
      label={messages.settings.changeSound}
      checked={settings.changeSound}
      onchange={(changeSound) => change({ changeSound })}
    />
  {/if}
  <div class="filter-field preference-field board-color">
    <label for="darts-color">{messages.settings.boardColor}</label>
    <select
      id="darts-color"
      value={settings.color}
      onchange={(event) => {
        const color = event.currentTarget.value;
        if (color === 'green' || color === 'yellow' || color === 'violet') change({ color });
      }}
    >
      <option value="green">{messages.settings.green}</option>
      <option value="yellow">{messages.settings.yellow}</option>
      <option value="violet">{messages.settings.violet}</option>
    </select>
  </div>
  <SettingToggle
    label={messages.settings.celebrations}
    hint={messages.settings.celebrationHint}
    checked={settings.celebrations}
    onchange={(celebrations) => change({ celebrations })}
  />
</section>

<style>
  .sound-style {
    display: grid;
    gap: var(--space-2);
    align-items: end;
  }
  .sound-style .button {
    min-height: 48px;
  }
  .board-color {
    padding-top: var(--space-3);
    border-top: 1px solid var(--border);
  }
  @container content (width >= 22rem) {
    .sound-style {
      grid-template-columns: minmax(8rem, 1fr) auto;
    }
  }
</style>
