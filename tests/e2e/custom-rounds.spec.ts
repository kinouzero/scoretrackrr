import { savedCustomGame } from '../fixtures/custom-games';
import { waitForOfflineReady } from '../fixtures/offline';
import { expect, test } from '../fixtures/browser';
test('plays named custom rounds in order offline, resumes and undoes the final score', async ({
  page,
  context,
}) => {
  await page.goto('/');
  await waitForOfflineReady(page);
  await context.setOffline(true);
  await page.goto('/players/');
  for (const name of ['Alice', 'Bob']) {
    await page.getByRole('button', { name: 'Ajouter un joueur' }).click();
    await page.getByLabel('Pseudonyme').fill(name);
    await page.getByRole('button', { name: 'Enregistrer le profil' }).click();
    await expect(page.getByRole('dialog')).not.toBeVisible();
  }
  await page.goto('/games/');
  await savedCustomGame(page, 'Défi en manches', {
    target: undefined,
    turns: { rounds: 2, categories: ['Ouverture', 'Finale'] },
  });
  await page
    .getByRole('article', { name: 'Défi en manches', exact: true })
    .getByRole('link', { name: 'Jouer à ce jeu', exact: true })
    .click();
  const setup = page.getByRole('dialog');
  for (const name of ['Alice', 'Bob'])
    await setup.getByRole('checkbox', { name: `Sélectionner ${name}`, exact: true }).check();
  await expect(setup.getByLabel('Organisateur sur cet appareil')).toHaveCount(0);
  await setup.getByRole('button', { name: 'Créer la partie', exact: true }).click();
  await page.getByRole('button', { name: 'Démarrer la partie', exact: true }).click();
  const score = page.getByLabel('Points', { exact: true });
  const record = page.getByRole('button', { name: 'Enregistrer le score', exact: true });
  const undo = page.getByRole('button', { name: 'Annuler cette saisie', exact: true });
  await expect(
    page.getByText('Manche 1/2 · Ouverture · Au tour de Alice', { exact: true }),
  ).toBeVisible();
  await score.fill('2');
  await record.click();
  await expect(
    page.getByText('Manche 1/2 · Ouverture · Au tour de Bob', { exact: true }),
  ).toBeVisible();
  await expect(page.getByLabel('Qui marque ?', { exact: true })).toHaveCount(0);
  await score.fill('8');
  await undo.click();
  await page.getByRole('button', { name: 'Confirmer', exact: true }).click();
  await expect(page.getByText('Manche 1/2 · Ouverture · Au tour de Alice')).toBeVisible();
  await expect(score).toHaveValue('0');
  await score.fill('2');
  await record.click();
  await expect(page.getByText('Manche 1/2 · Ouverture · Au tour de Bob')).toBeVisible();
  await page.getByRole('button', { name: 'Corriger cette saisie', exact: true }).click();
  const correction = page.getByRole('dialog');
  await expect(correction).toContainText('Alice');
  await expect(correction.getByRole('combobox')).toHaveCount(0);
  await correction.getByLabel('Points', { exact: true }).fill('3');
  await correction.getByRole('button', { name: 'Confirmer', exact: true }).click();
  await expect(correction).not.toBeVisible();
  await expect(page.getByRole('region', { name: 'Scores', exact: true })).toContainText('Alice3');
  await expect(page.getByText('Manche 1/2 · Ouverture · Au tour de Bob')).toBeVisible();
  await score.fill('1');
  await record.click();
  await expect(
    page.getByText('Manche 2/2 · Finale · Au tour de Alice', { exact: true }),
  ).toBeVisible();
  await page.reload();
  await expect(
    page.getByText('Manche 2/2 · Finale · Au tour de Alice', { exact: true }),
  ).toBeVisible();
  await score.fill('0');
  await record.click();
  await expect(
    page.getByText('Manche 2/2 · Finale · Au tour de Bob', { exact: true }),
  ).toBeVisible();
  await score.fill('5');
  await record.click();
  await expect(page.getByText('Victoire : Bob', { exact: true })).toBeVisible();
  await expect(undo).toHaveCount(1);
  await undo.click();
  await page.getByRole('button', { name: 'Confirmer', exact: true }).click();
  await expect(
    page.getByText('Manche 2/2 · Finale · Au tour de Bob', { exact: true }),
  ).toBeVisible();
  await score.fill('0');
  await record.click();
  await expect(page.getByText('Victoire : Alice', { exact: true })).toBeVisible();
  await page.reload();
  await expect(page.getByText('Victoire : Alice', { exact: true })).toBeVisible();
});
