<script lang="ts">
  import { messages } from '#lib/i18n/index';
  import Icon from './Icon.svelte';
  let {
    icon,
    label,
  }: {
    icon: 'replay' | 'undo' | 'edit' | 'pause' | 'cancel' | 'flag';
    label: string;
  } = $props();
</script>

<Icon name={icon} />
<span class="action-label">{label}</span>
<span class="action-short" aria-hidden="true" title={label}>{messages.play.actions[icon]}</span>

<style>
  .action-short {
    display: none;
  }
  @container content (width < 64rem) {
    .action-label {
      position: absolute;
      width: 1px;
      height: 1px;
      overflow: hidden;
      clip-path: inset(50%);
      white-space: nowrap;
    }
    .action-short {
      display: inline;
    }
  }
</style>
