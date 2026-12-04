defmodule Ticketing.MigrationRepo.Migrations.InstallObanAndAvailablePriorityIndex do
  use Ecto.Migration

  def up do
    Oban.Migration.up(version: 14, prefix: "public")

    create index(:oban_jobs, [:queue, :state, :priority, :scheduled_at, :id],
             name: :oban_jobs_available_priority_index,
             prefix: "public",
             where: "state = 'available'"
           )
  end

  def down do
    drop index(:oban_jobs, [:queue, :state, :priority, :scheduled_at, :id],
           name: :oban_jobs_available_priority_index,
           prefix: "public"
         )

    Oban.Migration.down(version: 1, prefix: "public")
  end
end
