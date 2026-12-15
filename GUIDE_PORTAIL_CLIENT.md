# Portail client AutoGarage Pro — mise en service

1. **Base** : exécuter `supabase/migrations/20261125_portail_client.sql` (SQL Editor Supabase). Test : `supabase/tests/portail_client.test.sql` (0 échec attendu).
2. **Connexion cloud** : se connecter à l'app avec un compte e-mail (admin ou chef). Inactif en essai/démo.
3. **Paramétrage** → renseigner raison sociale, téléphone, adresse → bloc **🌐 Portail client** → **Générer le portail client** → `portail-client.html`.
4. **Publier** ce fichier (Vercel, Netlify, OVH…). Renseigner son adresse dans le bloc pour les messages clients.
5. **Accès client** : choisir le client → **Générer le code** → envoyer par WhatsApp (code affiché une seule fois). Identifiant client : téléphone, e-mail ou plaque.
6. **Révoquer** un accès depuis la liste « Accès actifs ».

## Sécurité
- Fichier public : URL + clé publishable uniquement. Aucune table ouverte à `anon`.
- Seule porte d'entrée : RPC `portail_connexion` (security definer) — code bcrypt, blocage 15 min après 5 échecs, journal `portail_journal`, données du seul client, champs en liste blanche.
- Génération/révocation de code réservées aux rôles admin et chef.
- CSP stricte, pas d'indexation, échappement de toutes les données affichées.
