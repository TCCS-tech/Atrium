module Admin
  class SecurityContactsController < BaseController
    def create
      @contact = SecurityContact.new(contact_params)
      @contact.created_by = current_user

      if @contact.save
        redirect_to admin_tools_path, notice: "Added #{@contact.name} (#{@contact.phone}) to the security team."
      else
        redirect_to admin_tools_path, alert: @contact.errors.full_messages.to_sentence
      end
    end

    def destroy
      contact = SecurityContact.find(params[:id])
      name = contact.name
      contact.destroy!
      redirect_to admin_tools_path, notice: "Removed #{name} from the security team."
    end

    private

    def contact_params
      params.expect(security_contact: [ :name, :phone ])
    end
  end
end
