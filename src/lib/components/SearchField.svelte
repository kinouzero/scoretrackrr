<script lang="ts">
  import Icon from './Icon.svelte';

  let {
    id,
    label,
    value = $bindable(''),
    placeholder,
    disabled = false,
    maxlength,
    oninput,
  }: {
    id: string;
    label: string;
    value: string;
    placeholder?: string;
    disabled?: boolean;
    maxlength?: number;
    oninput: () => void;
  } = $props();
</script>

<div class="filter-field">
  <label for={id}>{label}</label>
  <div class="search-input">
    <Icon name="search" />
    <input {id} type="search" bind:value {placeholder} {disabled} {maxlength} {oninput} />
  </div>
</div>

<style>
  .search-input {
    position: relative;
  }
  .search-input :global(.icon) {
    position: absolute;
    top: 50%;
    transform: translateY(-50%);
    inset-inline-start: 0.9rem;
    color: var(--muted-text);
    pointer-events: none;
  }
  .search-input:focus-within :global(.icon) {
    color: var(--accent);
  }
  input {
    display: block;
    padding-inline-start: 2.7rem;
    box-shadow: var(--shadow);
  }
  input::placeholder {
    color: var(--muted-text);
    opacity: 1;
  }
  input:focus {
    border-color: var(--accent);
  }
</style>
