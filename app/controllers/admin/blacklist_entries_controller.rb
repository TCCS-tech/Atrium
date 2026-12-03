module Admin
  class BlacklistEntriesController < BaseController
    before_action :set_entry, only: %i[edit update destroy]

    def index
      @entries = BlacklistEntry.includes(:created_by).alphabetical
      if params[:q].present?
        term = "%#{BlacklistEntry.sanitize_sql_like(params[:q].strip)}%"
        @entries = @entries.where("firstname ILIKE :q OR lastname ILIKE :q OR phone ILIKE :q OR notes ILIKE :q", q: term)
      end
    end

    def new
      @entry = BlacklistEntry.new
    end

    def create
      @entry = BlacklistEntry.new(entry_params)
      @entry.created_by = current_user

      if @entry.save
        redirect_to admin_blacklist_entries_path, notice: "Added #{@entry.full_name} to the campus blocklist."
      else
        render :new, status: :unprocessable_entity
      end
    end

    def edit
    end

    def update
      if @entry.update(entry_params)
        redirect_to admin_blacklist_entries_path, notice: "Updated blocklist entry for #{@entry.full_name}."
      else
        render :edit, status: :unprocessable_entity
      end
    end

    def destroy
      name = @entry.full_name
      @entry.destroy!
      redirect_to admin_blacklist_entries_path, notice: "Removed #{name} from the blocklist."
    end

    private

    def set_entry
      @entry = BlacklistEntry.find(params[:id])
    end

    def entry_params
      params.expect(blacklist_entry: [ :firstname, :lastname, :date_of_birth, :phone, :notes ])
    end
  end
end
