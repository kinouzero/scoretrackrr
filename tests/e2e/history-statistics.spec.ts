import { savedCustomGame } from '../fixtures/custom-games';
import { waitForOfflineReady } from '../fixtures/offline';
import { expect, test } from '../fixtures/browser';
test('filters history and shows the finished match in the offline dashboard', async ({
  page,
  context,
}) => {
  await page.goto('/');
  await waitForOfflineReady(page);
  await context.setOffline(true);
  const navigation = page.getByRole('navigation');
  await navigation.getByRole('link', { name: 'Joueurs' }).click();
  const tabs = page.getByRole('group', { name: 'Joueurs et équipes' });
  await tabs.getByRole('link', { name: 'Équipes' }).click();
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('L’esprit d’équipe');
  await expect(navigation.getByRole('link', { name: 'Joueurs' })).toHaveAttribute(
    'aria-current',
    'page',
  );
  await expect(navigation.getByRole('link', { name: 'Équipes' })).toHaveCount(0);
  await tabs.getByRole('link', { name: 'Joueurs' }).click();
  await navigation.getByRole('link', { name: 'Stats' }).click();
  await expect(page.getByText('Pas encore de résultats')).toBeVisible();
  await navigation.getByRole('link', { name: 'Joueurs' }).click();
  for (const name of ['Alice', 'Bob']) {
    await page.getByRole('button', { name: 'Ajouter un joueur' }).click();
    await page.getByLabel('Pseudonyme').fill(name);
    await page.getByRole('button', { name: 'Enregistrer le profil' }).click();
    await expect(page.getByRole('dialog')).not.toBeVisible();
  }
  await page.goto('/games/');
  await savedCustomGame(page, 'Course historique', { target: 10 });
  await page
    .getByRole('article', { name: 'Course historique', exact: true })
    .getByRole('link', { name: 'Jouer à ce jeu', exact: true })
    .click();
  const setup = page.getByRole('dialog');
  for (const name of ['Alice', 'Bob'])
    await setup.getByRole('checkbox', { name: `Sélectionner ${name}`, exact: true }).check();
  await expect(setup.getByLabel('Organisateur sur cet appareil')).toHaveCount(0);
  await setup.getByRole('button', { name: 'Créer la partie', exact: true }).click();
  await page.getByRole('button', { name: 'Démarrer la partie', exact: true }).click();
  await page.getByLabel('Qui marque ?', { exact: true }).selectOption({ label: 'Alice' });
  await page.getByLabel('Points', { exact: true }).fill('10');
  await page.getByRole('button', { name: 'Enregistrer le score', exact: true }).click();
  await expect(page.getByText('Victoire : Alice', { exact: true })).toBeVisible();
  await expect(
    page.getByRole('button', { name: 'Exporter cette partie et son journal', exact: true }),
  ).toHaveCount(0);
  await expect(
    page.getByRole('link', { name: 'Télécharger l’archive JSON de la partie', exact: true }),
  ).toHaveCount(0);
  const journal = page.getByRole('list', { name: 'Historique des actions', exact: true });
  await expect(journal.getByRole('listitem')).toHaveCount(2);
  await expect(journal).toContainText('Saisie pour Alice');
  await page.getByRole('link', { name: 'Toutes les parties', exact: true }).click();
  const card = page
    .getByRole('article')
    .filter({ has: page.getByRole('heading', { name: 'Course historique', exact: true }) });
  await expect(
    card.getByRole('list', { name: 'Paramètres de la partie', exact: true }).getByRole('listitem'),
  ).toHaveText(['Chacun pour soi', '2 joueurs', 'Objectif · 10 points']);
  const filters = page.locator('.history-search-controls');
  await expect(filters.locator('input[type=date]')).toHaveCount(0);
  const search = page.getByRole('searchbox', { name: 'Rechercher une partie', exact: true });
  await expect(page.getByRole('searchbox')).toHaveCount(1);
  await expect(page.locator('#history-player, #history-team')).toHaveCount(0);
  await search.fill('absent');
  await expect(
    page.getByRole('list', { name: 'Parties enregistrées', exact: true }).getByRole('listitem'),
  ).toHaveCount(0);
  await search.fill('Course ALICE');
  await filters.getByLabel('État de la partie', { exact: true }).selectOption('finished');
  await expect(page.getByRole('link', { name: 'Consulter', exact: true })).toHaveCount(1);
  await expect(page.getByText('Statistiques locales', { exact: true })).toHaveCount(0);
  await expect(
    page.getByRole('button', { name: 'Calculer les statistiques', exact: true }),
  ).toHaveCount(0);
  await page.reload();
  await expect(page.getByText('Statistiques locales', { exact: true })).toHaveCount(0);
  await expect(page.getByRole('link', { name: 'Consulter', exact: true })).toHaveCount(1);
  await page.getByRole('link', { name: 'Consulter', exact: true }).click();
  await expect(page.getByText('Victoire : Alice', { exact: true })).toBeVisible();

  await navigation.getByRole('link', { name: 'Stats' }).click();
  const standings = page.getByRole('table', { name: 'Classement' });
  await expect(standings.getByRole('row', { name: /Alice/ }).getByRole('cell')).toHaveText([
    '1',
    '1',
    '0',
    '0',
    /100\s*%/,
  ]);
  await page.getByLabel('Jeu', { exact: true }).selectOption({ label: 'Course historique' });
  await standings.getByRole('button', { name: /Alice/ }).click();
  const duels = page.getByRole('table', { name: 'Face-à-face' });
  await expect(duels.getByRole('row', { name: /Bob/ }).getByRole('cell')).toHaveText([
    '1',
    '1',
    '0',
    '0',
    /100\s*%/,
  ]);
  await page.getByLabel('Joueur', { exact: true }).selectOption({ label: 'Bob' });
  await expect(duels.getByRole('row', { name: /Alice/ }).getByRole('cell')).toHaveText([
    '1',
    '0',
    '1',
    '0',
    /0\s*%/,
  ]);
  await page.screenshot({ path: test.info().outputPath('stats-duels.png'), fullPage: true });
  await page.getByRole('button', { name: 'Classement' }).click();
  await expect(standings).toBeVisible();
  await page.getByRole('button', { name: 'Équipes', exact: true }).click();
  await expect(page.getByText('Aucune partie en équipe terminée')).toBeVisible();
  await page.reload();
  await expect(standings).toBeVisible();
  for (const width of [320, 768, 1280]) {
    await page.setViewportSize({ width, height: 820 });
    await expect
      .poll(() => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth))
      .toBe(true);
    await page.screenshot({
      path: test.info().outputPath('stats-' + width + '.png'),
      fullPage: true,
    });
  }

  // A transient event-read failure in another tab must clear when its next
  // live refresh succeeds, even when the last finished match disappears.
  const interrupted = await context.newPage();
  await interrupted.addInitScript(() => {
    const original = IDBIndex.prototype.openCursor;
    IDBIndex.prototype.openCursor = function (...args) {
      if (this.objectStore.name === 'scoreEvents') {
        IDBIndex.prototype.openCursor = original;
        throw new DOMException('Synthetic journal read failure', 'UnknownError');
      }
      return original.apply(this, args);
    };
  });
  await interrupted.goto('/stats/');
  await expect(interrupted.getByRole('alert')).toBeVisible();

  const other = await context.newPage();
  await other.goto('/matches/');
  await other
    .locator('.match-card')
    .getByRole('button', { name: 'Supprimer', exact: true })
    .click();
  await other.getByRole('dialog').getByRole('button', { name: 'Supprimer', exact: true }).click();
  await expect(page.getByText('Pas encore de résultats')).toBeVisible();
  await expect(page.getByRole('alert')).toHaveCount(0);
  await expect(interrupted.getByText('Pas encore de résultats')).toBeVisible();
  await expect(interrupted.getByRole('alert')).toHaveCount(0);
});
