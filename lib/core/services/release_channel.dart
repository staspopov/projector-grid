// Empty for regular builds. Example Beta value: 1.4.5-beta.2
const betaVersion = String.fromEnvironment('PROJECTOR_GRID_BETA');
const isBeta = betaVersion != '';
const appTitle = isBeta ? 'Projector Grid Beta $betaVersion' : 'Projector Grid';
