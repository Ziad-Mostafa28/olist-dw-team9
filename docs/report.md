# Short report: freight charges at Olist

**Submitted by:** زياد مصطفى حسن سلطان (Ziad Mostafa), academic number 200303  
**Team number:** 9, **Track:** I

Scope: delivered orders purchased from 1 January 2017 to 31 August 2018. LAB test rows are excluded.

## Use case

A marketplace manager wants to know where freight weighs most on the customer's bill, which products drive it, and which regions are changing. The answers can guide where to review freight offers first.

## Design choices

- `FactSales` keeps one row per delivered item, so sales and freight can be added at any level.
- `FactFreightMonth` stores sums per product, location and month. The ratio is computed after adding, which gives a weighted result.
- Sellers are versioned, so an old sale stays linked to the state the seller had at the time.
- Corrections rebuild only the affected months.

## Load results (real data)

| Batch | Items staged | Not delivered (excluded) | Loaded in FactSales |
|---|---:|---:|---:|
| B1 | 50,864 | 1,308 | 49,556 |
| B2 | 47,075 | 856 | 46,219 |
| B3 | 14,340 | 235 | 14,105 |
| **Total** | **112,279** | **2,399** | **109,880** |

The warehouse holds 96,211 delivered orders, **BRL 13,181,027.13** in sales and **BRL 2,196,782.78** in freight. These totals match the source for the same delivered orders.

## OLAP summary

| Year | Orders | Sales | Freight | Freight / sales |
|---|---:|---:|---:|---:|
| 2017 | 43,428 | 5,962,902.01 | 960,789.36 | 16.11% |
| 2018 (Jan to Aug) | 52,783 | 7,218,125.12 | 1,235,993.42 | 17.12% |
| Total | 96,211 | 13,181,027.13 | 2,196,782.78 | 16.67% |

The five operations and their outputs are in `sql/10_olap_queries.sql` and `results/10_olap_queries.txt`.

## Track I answers

### 1. Where is freight a large share of sales?

Mostly in the North and Northeast. The share is highest in Roraima (27.8%), but that is only 45 items. Among states with at least 500 items, **Maranhão leads with 26.2%**, then Piauí (24.2%), Rio Grande do Norte (22.8%) and Pernambuco (22.8%).

**São Paulo is lowest at 13.9%**, with BRL 15.16 per item against BRL 38.56 in Maranhão. Because São Paulo is so large, it still has the highest total freight: BRL 702,423, about 32% of the total.

### 2. How does freight differ between categories and weight bands?

| Weight band | Freight per item | Freight / sales |
|---|---:|---:|
| Up to 0.5 kg | 15.22 | 19.8% |
| 0.5 to 2 kg | 18.01 | 16.0% |
| 2 to 5 kg | 22.84 | 12.7% |
| 5 to 10 kg | 30.74 | 16.7% |
| Over 10 kg | 54.31 | 16.4% |

Heavier items cost more to ship per item, but **the lightest items have the highest share**, because their prices are low.

Among categories with at least 500 items, electronics has the highest share (29.5%), followed by office furniture (25.0%) and furniture decor (23.8%). Electronics freight is only BRL 16.74 per item; its share is high because its average price is about BRL 57. Office furniture is different: its freight itself is high, at BRL 40.17 per item. The lowest shares are small appliances and watches and gifts (both 8.4%).

### 3. Which regions changed most?

This compares January to August 2017 with the same months of 2018, and keeps states with at least 100 items in both periods.

| State | 2017 | 2018 | Change (points) |
|---|---:|---:|---:|
| Alagoas | 14.81% | 22.37% | +7.56 |
| Mato Grosso do Sul | 11.87% | 18.69% | +6.81 |
| Mato Grosso | 15.23% | 21.32% | +6.09 |
| Piauí | 19.77% | 24.93% | +5.16 |
| Sergipe | 28.39% | 23.38% | -5.01 |

Roraima (-20.1) and Tocantins (+9.5) moved more, but each had fewer than 100 items in 2017. Over the same months the national ratio rose from 16.02% to 17.12%.

## Suggestions to consider

- Review freight offers for Maranhão, Piauí and Pernambuco first: they combine a high share with a usable number of items.
- For products up to 0.5 kg, test bundles or a minimum basket value, because freight weighs most on low prices.
- Watch Alagoas, Mato Grosso and Mato Grosso do Sul, where the share rose most.

## Limitations

- Freight is the charge recorded for the customer. It is not the real logistics cost and says nothing about profit.
- The data shows differences, not causes. Distance, product mix and price can all affect the ratio.
- Small states have few items, so their ratios move easily.
- Cancelled and other undelivered orders are excluded.
- 2018 data ends in August, so full years cannot be compared.
- Seller history is not published by Olist; the relocation in the tests is simulated.

## Member contributions

| Member | Contribution |
|---|---|
| عمار سلامة السيد | _to be completed by the team_ |
| احمد ابراهيم علي ابراهيم منصور | _to be completed by the team_ |
| زياد مصطفى حسن سلطان (200303) | _to be completed by the team_ |
| سيف الدين طاهر صلاح حسن | _to be completed by the team_ |
