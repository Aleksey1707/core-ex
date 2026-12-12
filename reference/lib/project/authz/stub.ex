defmodule Project.Authz.Stub do
  @moduledoc "Заглушка порта проверки доступа: модель прав у приложения отсутствует."

  @behaviour Project.Authz

  @impl true
  def check(_user_type, _ns, _operations, %Core.Context{}), do: :ok
end
