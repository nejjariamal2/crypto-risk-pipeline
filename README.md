# Crypto Market Risk Monitor — pipeline de données end-to-end sur GCP

Pipeline batch horaire qui collecte les données de marché crypto (API CoinGecko), les historise
dans Cloud Storage et BigQuery, puis les transforme avec dbt en un schéma en étoile testé, avec un
historique SCD2 et des vues qui répondent à des questions de **gestion du risque**.
Toute l'infrastructure est déployée par Terraform et l'ensemble est orchestré par Airflow (Cloud Composer).

## 1. Le problème métier

Un *risk analyst* dans une fintech ou chez un gestionnaire d'actifs doit savoir chaque matin si son
exposition crypto présente un danger : un stablecoin qui décroche de son ancrage à 1 $, des actifs
devenus très volatils, des positions difficiles à revendre faute de liquidité, un secteur qui perd
des parts de marché. Ce suivi se fait souvent à la main (sites web + Excel).

Ce projet automatise ce suivi : chaque heure, une photo du marché est collectée, historisée et
transformée en indicateurs de risque directement interrogeables dans BigQuery.

> Exemple réel : en mars 2023, après la faillite de Silicon Valley Bank, l'USDC (censé valoir 1 $)
> est tombé autour de 0,87 $. La vue `bq1_stablecoin_depeg_alerts` est conçue pour lever ce type d'alerte.

Le pattern (données de marché + historique + indicateurs de risque) est le même que pour des cours
d'actions, des taux de change ou des taux d'intérêt dans une banque ; seule la source change.

## 2. La source : CoinGecko API (plan Demo gratuit)

- **API REST publique et documentée** : pas de scraping, aucune question de `robots.txt`. Le plan Demo
  (gratuit, clé requise) autorise ~10 000 appels/mois ; une exécution du pipeline en consomme 7, soit
  ~5 000 par mois en horaire. Attribution requise : *données fournies par [CoinGecko](https://www.coingecko.com)*.
- **Stable** : API versionnée (`/api/v3`), utilisée en production par de nombreux services.
- **Riche** : coins, catégories (secteurs), appartenance coin ↔ catégorie, données de marché.
- **Change en permanence** : prix, capitalisation et **rang** bougent d'une heure à l'autre, ce qui
  donne tout son sens au snapshot SCD2.

Aucun recoupement avec les sources des cours (BIM, InDrive, webscraper.io, World Bank).

## 3. Architecture

```mermaid
flowchart LR
    subgraph TF ["Terraform -- un seul terraform apply"]
      subgraph collect ["PART 1 - COLLECT"]
        S["CoinGecko API<br/>(plan Demo)"] --> F["Cloud Run function<br/>crypto-collect"]
        SM[("Secret Manager<br/>clé API")] -.-> F
        CS["Cloud Scheduler<br/>heartbeat horaire"] -.->|"OIDC"| F
        F -->|"1 fichier NDJSON / heure"| G[("Cloud Storage<br/>landing bucket")]
        G -->|"load job WRITE_TRUNCATE<br/>partition horaire"| L[("BigQuery<br/>crypto_landing.coingecko_raw")]
      end
      subgraph transform ["PART 2 - TRANSFORM"]
        O["Cloud Composer<br/>DAG crypto_risk_pipeline"] -->|"1. collect"| F
        O -->|"2. source freshness<br/>3. dbt build"| D["dbt"]
        L --> D
        D --> C[("crypto_curated<br/>tables typées")]
        D --> SN[("crypto_snapshots<br/>snap_coin_rank (SCD2)")]
        D --> M[("crypto_marts<br/>dim_* + fct_* + 5 vues métier")]
      end
    end
```

### Collecte et idempotence

- `run_id` = heure UTC tronquée. Chaque exécution écrit
  `gs://<projet>-crypto-landing/raw/coingecko/dt=AAAA-MM-JJ/run_AAAAMMJJTHH00Z.ndjson`
  (un fichier par run = l'historique brut).
- Le chargement BigQuery cible **uniquement la partition de l'heure** (`table$AAAAMMJJHH`) en
  `WRITE_TRUNCATE`. Relancer la même heure remplace la partition au lieu de dupliquer : le
  Cloud Scheduler et le DAG Airflow peuvent tous deux déclencher la collecte sans risque.
- La table landing garde le JSON brut (`payload STRING`) ; le typage est fait dans dbt.

### Pourquoi du batch et pas du streaming ?

L'API est en *polling* REST (pas de flux d'événements) et un suivi de risque horaire suffit au
besoin métier. Le batch est plus simple, moins cher, idempotent et rejouable. Une évolution temps
réel de l'alerte de depeg est proposée en section 8.

### Configuration : rien n'est codé en dur

| Quoi | Où | Lu par |
|---|---|---|
| Noms (bucket, datasets, table, fonction, secret…), paramètres de collecte, catégories suivies | `collect/config/pipeline.yaml` | Terraform (`yamldecode`) **et** `collect/main.py` |
| Schéma de la table landing | `collect/config/landing_schema.json` | Terraform **et** `collect/main.py` |
| Projet, région, localisation BigQuery | `terraform/terraform.tfvars` | Terraform → variables d'env. de la fonction et de Composer |
| Seuils métier (depeg, liquidité, fenêtre de volatilité, top K) | `vars` de `transformation/dbt/dbt_project.yml` | dbt |

## 4. Modèle de données (dbt)

**Curated** (`crypto_curated`) : `curated_coin_market` (typage, garde-fous : prix ≥ 0, cap ≥ 0,
volume ≥ 0, rang > 0, dédoublonnage par run × coin), `curated_category`, `curated_coin_category`,
`curated_coin_latest`.

**Snapshot SCD2** (`crypto_snapshots.snap_coin_rank`) : stratégie `check` sur
`market_cap_rank`, `symbol`, `coin_name` ; une nouvelle version à chaque changement de rang ; la
version est fermée quand un coin sort du top 250 (`invalidate_hard_deletes`).

**Schéma en étoile** (`crypto_marts`) :

| Table | Rôle | Grain / clé |
|---|---|---|
| `fct_coin_market_hourly` | Fait | **1 ligne par coin et par run horaire** (`coin_run_key`) |
| `dim_coin` | Dimension | `coin_id` (attributs courants, secteur principal, flag stablecoin USD) |
| `dim_category` | Dimension | `category_id` (secteurs suivis + `other`) |
| `dim_date` | Dimension | `date_key` |
| `dim_time` | Dimension | `hour_key` (0–23, moment de la journée) |

**Tests** : `unique`/`not_null` sur toutes les clés, `relationships` du fait vers les 4 dimensions,
`accepted_values` (entité landing, moment de la journée, statuts des vues), 3 tests singuliers
(`assert_fact_no_negative_values`, `assert_every_run_has_markets`,
`assert_stablecoin_price_plausible` en *warn*), et `dbt source freshness` (warn 2 h, error 6 h).

## 5. Questions métier (vues dans `crypto_marts`)

| Vue | Question |
|---|---|
| `bq1_stablecoin_depeg_alerts` | Un stablecoin USD s'éloigne-t-il de 1 $ en ce moment, et quel a été son pire écart ? (`ok` / `alert` / `critical`) |
| `bq2_coin_volatility` | Quels coins ont été les plus volatils sur les 72 dernières heures ? |
| `bq3_sector_rotation` | Quels secteurs gagnent ou perdent des parts de capitalisation ? |
| `bq4_liquidity_risk` | Quels coins seraient les plus difficiles à revendre (volume 24 h / capitalisation) ? |
| `bq5_rank_movers` | Quels coins ont le plus bougé au classement, lesquels entrent ou sortent du top 50 ? (utilise le SCD2) |

## 6. Déploiement et exécution

Prérequis : un projet GCP avec facturation, `gcloud`, Terraform ≥ 1.5, Python 3.11+, et une
**clé Demo CoinGecko** (compte gratuit sur coingecko.com → Developer Dashboard).

```bash
# 0. Authentification
gcloud auth login
gcloud auth application-default login
gcloud config set project <PROJECT_ID>

# 1. Variables Terraform
cd terraform
cp terraform.tfvars.example terraform.tfvars   # renseigner project_id (fichier git-ignoré)
terraform init

# 2. Vérifier la facturation, activer les 2 APIs dont Terraform a besoin pour gérer les autres,
#    puis créer les APIs et le conteneur du secret
gcloud billing projects describe <PROJECT_ID>        # billingEnabled: true
gcloud services enable cloudresourcemanager.googleapis.com serviceusage.googleapis.com
terraform apply -target=google_project_service.apis -target=google_secret_manager_secret.api_key

# 3. Ajouter la vraie clé à la main (seule étape non automatisée, comme dans le projet du cours)
printf '%s' 'VOTRE_CLE_DEMO' | gcloud secrets versions add coingecko-api-key --data-file=-

# 4. Déployer la collecte (bucket, BigQuery, fonction, scheduler horaire, datasets dbt)
terraform apply

# 5. Tester la collecte tout de suite
curl -X POST -H "Authorization: Bearer $(gcloud auth print-identity-token)" \
  "$(terraform output -raw collect_url)"
```

Lancer dbt en local, depuis la racine du repo (utile avant d'avoir Composer) :

```bash
pip install "dbt-bigquery~=1.9"
cp collect/.env.example collect/.env           # renseigner PIPELINE_PROJECT (et la clé si collecte locale)
set -a; source collect/.env; set +a
cd transformation/dbt
dbt debug --profiles-dir .
dbt source freshness --profiles-dir .
dbt build --profiles-dir .
```

Orchestration avec Cloud Composer (pour la démo) :

```bash
# terraform.tfvars : enable_composer = true   (optionnel : enable_scheduler = false)
terraform apply        # ~25 min ; le DAG et le projet dbt sont envoyés dans le bucket Composer
terraform output airflow_uri
```

Le DAG `crypto_risk_pipeline` exécute `collect → dbt_source_freshness → dbt_build` toutes les heures
(à :15). Si `composer_image_version` est refusée, reprendre la valeur utilisée dans le projet du cours.

## 7. Coûts et sécurité

- **Cloud Composer est facturé même à l'arrêt.** Il est désactivé par défaut (`enable_composer = false`),
  à activer uniquement pour la démo, puis `terraform destroy` une fois la démo faite.
- Cloud Run function, Cloud Scheduler, Cloud Storage et BigQuery restent dans des volumes minimes.
- La fonction n'est pas publique : seuls le Scheduler et Composer (via OIDC) peuvent l'appeler.
- La clé API est uniquement dans Secret Manager. `.env`, `terraform.tfvars` et `*.tfstate` sont dans
  `.gitignore` et ne sont jamais commités.

## 8. Limites (honnêtes) et évolutions

- **Historique court** : la collecte a démarré quelques jours avant la remise ; volatilité et rotation
  sectorielle portent sur une fenêtre courte.
- **Volatilité approchée** : calculée sur des photos horaires, pas sur des données tick par tick.
- **Rendement entre deux runs** : seuls les runs consécutifs (écart de 1 h) sont utilisés pour la volatilité.
- **Secteur principal** : un coin appartenant à plusieurs catégories est rattaché à une seule, selon
  l'ordre de priorité de `pipeline.yaml` ; les coins hors catégories suivies tombent dans `other`.
- **Liquidité approchée** par le ratio volume 24 h / capitalisation (pas de profondeur de carnet d'ordres).
- **Top 250 seulement** : un stablecoin hors top 250 n'est pas surveillé.
- **Licence** : le plan Demo n'est pas destiné à un usage commercial.

Évolutions possibles : alerte de depeg en quasi temps réel (WebSocket + Pub/Sub + Dataflow),
notification Slack/email quand `depeg_status != 'ok'`, dashboard Looker Studio sur les vues métier.
