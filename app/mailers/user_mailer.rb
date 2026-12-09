class UserMailer < ApplicationMailer
  def session_stopped_email
    @user = params[:user]
    @title = params[:title]
    @time = params[:time]
    mail(to: @user.email, subject: "#{@title} stopped streaming at #{@time}")
  end

  def export_sessions
    attachments[params[:zip_filename]] = params[:zip_file]

    mail(to: params[:email], subject: 'Exported AirCasting Sessions')
  end

  # `direction` is 'above' or 'below'; absent means 'above', which is what a
  # job enqueued before the 'below' alerts existed carries.
  def threshold_exceeded_email
    user = params[:user]
    @title = params[:title]
    @sensor = params[:sensor]
    @below = params[:direction].to_s == 'below'

    subject =
      if @below
        "#{@sensor} Dropped Below Threshold"
      else
        "#{@sensor} Threshold Exceeded"
      end

    mail(to: user.email, subject: subject)
  end

  def account_delete_email(email, code)
    @code = code
    mail(to: email, subject: 'AirCasting Account Deletion Verification Code')
  end
end
