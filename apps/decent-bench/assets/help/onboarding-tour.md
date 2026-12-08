# Your First Loop: Import, Query, Export

This short tour uses the bundled sample datasets.

1. **Import a sample.** Open **Help > Onboarding & Samples** and choose
   *Import sample customers*. The CSV opens in the import wizard; keep the
   defaults and import into a new `/tmp` database.
2. **Query it.** Open a new query tab and run:

   ```sql
   SELECT city, COUNT(*) AS customers
   FROM customers
   GROUP BY city
   ORDER BY customers DESC;
   ```

3. **Shape it.** Use the results grid's page tools to filter or sort the loaded
   rows, or right-click a cell to copy it as SQL.
4. **Check quality.** Open **Tools > Data Quality Dashboard** to profile the
   imported table and run the default rules.
5. **Prove what happened.** Open **Tools > Provenance & Audit...** and select
   `customers` to see the import event, row count, source path, and warnings.
6. **Export it.** Use **Export** to write CSV or JSON, and review the export
   summary.

Repeat the loop with `orders.csv` and join the two tables on `customer_id`.
