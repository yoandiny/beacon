# Beacon Backend — Spécification technique

## 1. Vue d'ensemble

**Nom du service :** `beacon-backend`
**Rôle :** API de suivi de position (device tracking / balise GPS) exposant un lien public unique par appareil, permettant de consulter la dernière position connue et un statut SOS.

**Stack :**
- Runtime : Node.js (ESM)
- Framework : Express
- Base de données : PostgreSQL (optionnelle, via `pg`), avec **fallback automatique vers un stockage JSON local** si `DATABASE_URL` est absent ou la connexion échoue
- CORS activé globalement

**Persistance actuelle :** Le code utilise uniquement le stockage JSON en mémoire + fichier (`data/trackers.json`). La connexion PostgreSQL est initialisée et testée (`SELECT 1`) mais **aucune requête SQL n'est encore branchée** sur les routes — `dbReady` est calculé mais jamais utilisé pour aiguiller la logique. C'est un point à clarifier/compléter (voir §6).

---

## 2. Modèle de données

### 2.1 Device
| Champ | Type | Description |
|---|---|---|
| `id` | UUID | Identifiant interne |
| `android_id` | string | Identifiant de l'appareil Android |
| `display_name` | string | Nom affiché |
| `created_at` | ISO 8601 string | Date de création |

### 2.2 TrackingLink
| Champ | Type | Description |
|---|---|---|
| `id` | UUID | Identifiant interne |
| `device_id` | UUID | Référence vers `Device.id` |
| `uuid` | string | Identifiant public exposé dans l'URL de tracking |
| `is_active` | boolean | Le lien est-il actif |
| `created_at` | ISO 8601 string | Date de création |

### 2.3 GpsPosition
| Champ | Type | Description |
|---|---|---|
| `id` | UUID | Identifiant interne |
| `tracking_link_id` | UUID | Référence vers `TrackingLink.id` |
| `latitude` | number | Latitude |
| `longitude` | number | Longitude |
| `accuracy` | number \| null | Précision GPS (mètres) |
| `sos_active` | boolean | Statut SOS au moment de l'envoi |
| `recorded_at` | ISO 8601 string | Horodatage serveur de l'enregistrement |

### 2.4 État initial (seed)
Au premier démarrage (ou si `data/trackers.json` est absent/invalide), un jeu de données de démonstration est généré : un `Device` (`android-demo`) lié à un `TrackingLink` (`uuid: demo-uuid`), sans position GPS.

---

## 3. Endpoints API

### `GET /api/health`
Vérifie que le service est en ligne.

**Réponse `200`**
```json
{ "ok": true, "service": "beacon-backend" }
```

---

### `GET /api/track/:uuid`
Récupère l'état courant d'un appareil via son lien de tracking public.

**Paramètres URL**
- `uuid` (string, requis) — identifiant public du `TrackingLink`

**Réponse `200`**
```json
{
  "linked": true,
  "uuid": "demo-uuid",
  "deviceId": "uuid",
  "androidId": "android-demo",
  "sosActive": false,
  "lastPosition": {
    "lat": -18.9137,
    "lng": 47.5361,
    "accuracy": 12.5,
    "recordedAt": "2026-07-09T10:00:00.000Z"
  } // ou null si aucune position enregistrée
}
```

**Réponse `404`** — lien inexistant ou inactif (`is_active: false`)
```json
{ "error": "Aucun appareil associé à ce lien" }
```

---

### `POST /api/track/:uuid/position`
Enregistre une nouvelle position GPS pour l'appareil lié à `uuid`.

**Paramètres URL**
- `uuid` (string, requis)

**Corps de la requête** (JSON) — formats acceptés (rétrocompatibilité) :
```json
{
  "latitude": -18.9137,
  "longitude": 47.5361,
  "accuracy": 12.5,
  "sosActive": false
}
```
ou via un objet imbriqué `lastPosition` :
```json
{
  "lastPosition": { "lat": -18.9137, "lng": 47.5361, "accuracy": 12.5 },
  "sosActive": false
}
```
> Ordre de résolution : `payload.latitude` → `payload.lastPosition.lat` → `payload.lat` (idem pour la longitude/accuracy).

**Réponse `200`**
```json
{
  "id": "uuid",
  "trackingLinkId": "uuid",
  "sosActive": false,
  "lastPosition": {
    "lat": -18.9137,
    "lng": 47.5361,
    "accuracy": 12.5,
    "recordedAt": "2026-07-09T10:00:00.000Z"
  }
}
```

**Réponse `400`** — coordonnées manquantes
```json
{ "error": "latitude and longitude are required" }
```

**Réponse `404`** — lien inexistant ou inactif
```json
{ "error": "Aucun appareil associé à ce lien" }
```

---

## 4. Architecture & comportement au démarrage

1. `app.listen()` démarre le serveur HTTP sur `PORT` (défaut `3001`).
2. `loadStore()` charge `data/trackers.json` ; en cas d'échec (fichier absent/JSON invalide), régénère un état seed et le persiste.
3. `initializeDatabase()` teste la connexion PostgreSQL si `DATABASE_URL` est défini, sans jamais l'utiliser pour les lectures/écritures actuelles.
4. Chaque écriture (`POST /position`) réécrit intégralement `data/trackers.json` (pas d'écriture incrémentale/append).

**Variables d'environnement**
| Variable | Défaut | Usage |
|---|---|---|
| `PORT` | `3001` | Port d'écoute HTTP |
| `DATABASE_URL` | — | Chaîne de connexion PostgreSQL (optionnelle) |
| `DATABASE_SSL` | `false` | Si `'true'`, active SSL avec `rejectUnauthorized: false` |

---

## 5. Limites connues du code actuel

- **Pas de persistance PostgreSQL réelle** : `pool` et `dbReady` existent mais aucune route ne les utilise ; tout transite par le fichier JSON.
- **Pas d'authentification** sur `POST /position` : n'importe qui connaissant un `uuid` peut injecter des positions.
- **Pas de validation stricte** des types (`Number(latitude)` peut produire `NaN` sans rejet explicite si l'entrée est une chaîne non numérique).
- **`getLatestPosition` en O(n log n) à chaque appel** : tri de tout le tableau `gpsPositions` sans index ni limite — problème de scalabilité si l'historique grossit.
- **Écriture disque à chaque position** (`saveStore()` réécrit tout le fichier) : goulot d'étranglement en cas de fréquence d'envoi élevée (ex. mise à jour GPS toutes les 5–10s).
- **CORS ouvert à toutes origines** (`cors()` sans configuration).
- **Pas de rate limiting** ni de rotation/purge des anciennes positions.
- **Pas de route pour créer un `Device`/`TrackingLink`** : uniquement le seed de démonstration ; l'enregistrement d'un nouvel appareil n'est pas exposé via l'API.

---

## 6. Points à clarifier avant mise en production

1. Le service doit-il basculer réellement sur PostgreSQL quand `dbReady === true`, ou le JSON est-il volontairement le stockage cible (mode démo/dev uniquement) ?
2. Faut-il un mécanisme d'auth (token par device, clé API) pour `POST /position`, notamment dans le contexte d'une app SOS où l'intégrité des données de position est critique ?
3. Politique de rétention des positions (garder tout l'historique vs. ne garder que la dernière position par lien) ?
4. Faut-il exposer des endpoints CRUD pour `devices` et `trackingLinks` (création, désactivation d'un lien, régénération d'UUID) ?

---

*Généré à partir de l'analyse du fichier `server.js` fourni.*
