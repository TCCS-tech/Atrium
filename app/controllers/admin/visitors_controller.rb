module Admin
  class VisitorsController < BaseController
    before_action :set_visitor, only: %i[show edit update destroy]

    def index
      @visitors_version = "#{User.count}:#{User.maximum(:updated_at)&.to_f}:#{Visit.count}:#{Visit.maximum(:updated_at)&.to_f}"

      if request.format.json?
        render json: { version: @visitors_version }
        return
      end

      @query = params[:q].to_s.strip
      @user_type = params[:user_type].presence
      @role = params[:role].presence
      @visited_on = parse_date(params[:visited_on])

      scope = User.order(:lastname, :firstname)
      scope = scope.search(@query) if @query.present?
      scope = scope.where(user_type: @user_type) if @user_type.present? && User::USER_TYPES.include?(@user_type)
      scope = scope.where(role: @role) if @role.present? && User::ROLES.include?(@role)
      scope = scope.visited_on(@visited_on) if @visited_on.present?

      @visitors = paginate(scope, per_page: 100)
    end

    def new
      @kind = params[:kind] == "visitor" ? "visitor" : "admin"
      @visitor = if @kind == "visitor"
        User.new(role: "visitor", user_type: "guardian")
      else
        User.new(role: "admin", user_type: "employee")
      end
    end

    def create
      @kind = params[:kind] == "visitor" ? "visitor" : "admin"
      @visitor = User.new(visitor_params)

      if @kind == "visitor"
        @visitor.role = "visitor" if params.dig(:user, :role).blank?
        @visitor.assign_license!(license_number: params[:license_number], state: @visitor.license_state)
      else
        @visitor.role = "admin" if params.dig(:user, :role).blank?
        @visitor.user_type = "employee" if params.dig(:user, :user_type).blank?
      end

      saved = @kind == "visitor" ? @visitor.save(context: :kiosk_registration) : @visitor.save

      if saved
        LicensePhotoCropper.crop_and_attach(@visitor) if @visitor.license_front_image.attached?
        if @kind == "visitor"
          redirect_to admin_visitor_path(@visitor), notice: "Added visitor #{@visitor.full_name}."
        else
          redirect_to admin_visitors_path, notice: "Added #{@visitor.full_name} as an Admin. They can now sign in with Google SSO."
        end
      else
        @license_number = params[:license_number]
        render :new, status: :unprocessable_entity
      end
    end

    def show
      @visits = @visitor.visits.recent.limit(50)
      @student_relations = if @visitor.guardian?
        BlackbaudRelation.student_relations_for(
          firstname: @visitor.firstname,
          lastname: @visitor.lastname
        )
      else
        []
      end
    end

    def edit
    end

    def update
      if @visitor.update(visitor_params)
        redirect_to admin_visitor_path(@visitor), notice: "Visitor profile updated."
      else
        render :edit, status: :unprocessable_entity
      end
    end

    def destroy
      if @visitor == current_user
        redirect_to admin_visitor_path(@visitor), alert: "You cannot delete your own account."
        return
      end

      name = @visitor.full_name
      @visitor.destroy!
      redirect_to admin_visitors_path, notice: "Deleted #{name} and all associated records."
    end

    private

    def set_visitor
      @visitor = User.find(params[:id])
    end

    def visitor_params
      params.expect(user: [ :firstname, :lastname, :phone, :email, :company, :user_type, :role, :date_of_birth, :license_state, :license_front_image ])
    end

    def parse_date(value)
      return nil if value.blank?

      Date.iso8601(value.to_s.strip)
    rescue Date::Error
      nil
    end
  end
end
