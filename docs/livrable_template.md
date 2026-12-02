# Capstone — <Votre nom>

**Repo GitHub :** https://github.com/<user>/crypto-risk-pipeline

## Source de données et choix

API CoinGecko (plan Demo gratuit) : données de marché crypto, catégories (secteurs) et
appartenance coin ↔ secteur. Choisie parce qu'elle est légale (API officielle), stable, assez riche
pour un schéma en étoile, et qu'elle change toutes les heures (rang, prix), ce qui rend le SCD2 utile.

**Problème métier :** automatiser le suivi du risque de marché crypto pour un *risk analyst*
(depeg des stablecoins, volatilité, liquidité, rotation sectorielle).

## Architecture

<!-- Coller le diagramme mermaid du README du repo -->

## Questions métier

1. Un stablecoin USD s'éloigne-t-il de 1 $ ? (`bq1_stablecoin_depeg_alerts`)
2. Quels coins sont les plus volatils sur 72 h ? (`bq2_coin_volatility`)
3. Quels secteurs gagnent / perdent des parts de marché ? (`bq3_sector_rotation`)
4. Quels coins sont les moins liquides ? (`bq4_liquidity_risk`)
5. Quels coins bougent le plus au classement / entrent ou sortent du top 50 ? (`bq5_rank_movers`, SCD2)

## Preuve d'exécution

![DAG vert](dag_run.png)
![Marts dans BigQuery](bigquery_marts.png)
