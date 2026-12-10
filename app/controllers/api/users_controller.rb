module Api
  class UsersController < BaseController
    # `create` is the exception: it answers the envelope *and* the flat shape
    # it shipped with, side by side. See `render_signup_errors`. Everything
    # else here has no client reading the body and answers the envelope alone.
    include Api::ErrorRendering

    # TokenAuthenticatable was removed from Devise in 3.1
    # https://gist.github.com/josevalim/fb706b1e933ef01e4fb6
    before_action :authenticate_user_from_token!, except: :create
    # Additive: bearer is what v3 and the account-settings screens use. Basic
    # `<token>:X` still works and is what every shipped build sends.
    before_action :authenticate_user_from_bearer_token, except: :create
    before_action :authenticate_user!, except: :create

    respond_to :json

    def show
      respond_with current_user
    end

    def create
      user = User.new(user_params)

      if user.save
        respond_with user, location: api_user_url
      else
        render_signup_errors(user.errors)
      end
    end

    # Serves all three account-settings sheets. Any subset of the fields may
    # arrive; a password change additionally requires `current_password`.
    def update
      result =
        Api::UpdateUserAccount.new(
          user: current_user,
          params: account_params
        ).call

      if result.success?
        render json: result.value, status: :ok
      else
        # 422, not the envelope's default 400: the body parsed fine, it is the
        # account the server will not accept.
        render_validation_error(
          result.errors,
          message: 'Account could not be updated',
          status: :unprocessable_entity
        )
      end
    end

    def destroy
      current_user.destroy
      head :no_content
    end

    def delete_account_with_confirmation_code
      if confirmation_code_valid?
        current_user.destroy
        render_success_message('Account successfully deleted.')
      else
        render_error(ErrorCodes::UNAUTHORIZED, 'Invalid or expired confirmation code.')
      end
    end

    def settings
      contract =
        Api::UserSettingsContract.new.call(params.to_unsafe_hash[:data])
      result =
        Api::UpdateUserSettings.new(contract: contract, user: current_user).call

      if result.success?
        render json: result.value, status: :ok
      else
        render_validation_error(result.errors, message: 'Settings are invalid')
      end
    end

    private

    def user_params
      params.require(:user).permit(
        :username,
        :email,
        :password,
        :password_confirmation,
        :send_emails,
        :session_stopped_alert
      )
    end

    def account_params
      user = params[:user]
      return ActionController::Parameters.new.permit! unless user.is_a?(ActionController::Parameters)

      user.permit(:username, :email, :password, :password_confirmation, :current_password)
    end

    def render_signup_errors(errors)
      render json: errors.to_hash.merge(
        error_code: ErrorCodes::VALIDATION_ERROR,
        message: 'Account could not be created',
        fields: ValidationErrorsSerializer.call(errors)
      ), status: 422
    end

    def confirmation_code_valid?
      current_user.deletion_confirmation_code == params[:code] &&
        current_user.deletion_code_valid_until.future?
    end

    def render_success_message(message)
      render json: { message: message }, status: :ok
    end
  end
end
