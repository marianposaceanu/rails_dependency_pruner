# frozen_string_literal: true

# Action Mailbox's extension normally requires Mail as part of its public boot.
require "mail"

module RailsDependencyPruner
  module ActionMailboxLazyLoader
    PATH = "action_mailbox/mail_ext"

    module Source
      def from_source(...)
        EarlyBoot.load_lazy_require!(PATH)
        super
      end
    end

    module Message
      %i[
        bcc_addresses cc_addresses from_address recipients recipients_addresses
        reply_to_address to_addresses x_forwarded_to_addresses x_original_to_addresses
      ].each do |method_name|
        define_method(method_name) do |*args, **kwargs, &block|
          EarlyBoot.load_lazy_require!(PATH)
          super(*args, **kwargs, &block)
        end
      end
    end

    module Address
      def ==(other)
        EarlyBoot.load_lazy_require!(PATH)
        super
      end
    end

    module AddressClass
      def wrap(...)
        EarlyBoot.load_lazy_require!(PATH)
        super
      end
    end

    ::Mail.singleton_class.prepend(Source)
    ::Mail::Message.prepend(Message)
    ::Mail::Address.prepend(Address)
    ::Mail::Address.singleton_class.prepend(AddressClass)
  end
end
