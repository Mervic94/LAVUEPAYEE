
import React, { useState } from 'react';
import { useForm } from 'react-hook-form';
import { Form } from '@/components/ui/form';
import { Building, CreditCard, Wallet } from 'lucide-react';
import FormHeader from './FormHeader';
import AmountInput from './AmountInput';
import BankTransferFields from './BankTransferFields';
import PayPalFields from './PayPalFields';
import CreditCardFields from './CreditCardFields';
import MobileMoneyFields from './MobileMoneyFields';
import InfoSection from './InfoSection';
import SubmitButton from './SubmitButton';
import { Alert, AlertDescription } from '@/components/ui/alert';
import { supabase } from '@/integrations/supabase/client';
import { useToast } from '@/hooks/use-toast';

interface CashoutMethod {
  id: string;
  name: string;
  icon: React.ReactNode;
  image?: string;
  minPoints: number;
  conversionRate: number;
  processingTime: string;
  fees: string;
}

interface CashoutFormManagerProps {
  method: CashoutMethod;
  userPoints: number;
  onBack: () => void;
  onComplete: () => void;
}

const CashoutFormManager: React.FC<CashoutFormManagerProps> = ({ 
  method, 
  userPoints, 
  onBack, 
  onComplete 
}) => {
  const [isSubmitting, setIsSubmitting] = useState(false);
  const { toast } = useToast();
  const [convertedAmount, setConvertedAmount] = useState(0);
  
  const maxCashValue = Math.floor(userPoints * method.conversionRate);
  const minAmount = Math.ceil(method.minPoints * method.conversionRate);
  
  const form = useForm({
    defaultValues: {
      amount: String(Math.floor(maxCashValue / 2)), // Set default to half of max by default
      phoneNumber: '',
      email: '',
      accountName: '',
      iban: '',
      cardNumber: '',
      expiryDate: '',
      cvv: ''
    },
  });
  
  const watchAmount = form.watch('amount');
  const pointsNeeded = watchAmount ? Math.ceil(parseInt(watchAmount) / method.conversionRate) : 0;
  const isAmountValid = pointsNeeded <= userPoints && parseInt(watchAmount) > 0;
  
  // Update converted amount when amount changes
  React.useEffect(() => {
    if (watchAmount) {
      const amount = parseInt(watchAmount);
      setConvertedAmount(amount);
    }
  }, [watchAmount]);
  
  const onSubmit = async (values: any) => {
    if (isSubmitting) return;
    setIsSubmitting(true);
    const { phoneNumber, email, accountName, iban } = values;
    const { data, error } = await supabase.functions.invoke('process-withdrawal', {
      body: {
        amount_vuc: parseInt(values.amount),
        method: method.id,
        paymentDetails: { phoneNumber, email, accountName, iban },
      },
    });
    setIsSubmitting(false);
    const msg = (data as any)?.error || error?.message;
    if (msg) {
      let detail = (data as any)?.error;
      try { detail = detail || (await (error as any)?.context?.json())?.error; } catch { /* ignore */ }
      toast({ variant: 'destructive', title: 'Retrait refusé', description: detail || msg });
      return;
    }
    toast({ title: 'Demande de retrait envoyée', description: "Elle sera traitée par l'équipe finance." });
    onComplete();
  };

  return (
    <div className="space-y-6">
      <FormHeader userPoints={userPoints} onBack={onBack} />
      
      <div className="glass-card rounded-lg p-5 mb-6">
        <div className="flex items-center gap-3 mb-4 pb-4 border-b">
          <div className="h-12 w-12 bg-primary/10 rounded-full flex items-center justify-center overflow-hidden">
            {method.image ? (
              <img src={method.image} alt={method.name} className="w-9 h-9 object-contain" />
            ) : (
              method.id === 'bank-transfer' && <Building className="h-6 w-6 text-primary" />
            )}
          </div>
          <div>
            <h3 className="font-medium text-lg">{method.name}</h3>
            <p className="text-sm text-foreground/60">
              Taux de conversion: 1 LVP = {method.conversionRate} Vc
            </p>
          </div>
        </div>
        
        <Form {...form}>
          <form onSubmit={form.handleSubmit(onSubmit)} className="space-y-5">
            <AmountInput 
              form={form} 
              maxCashValue={maxCashValue} 
              pointsNeeded={pointsNeeded} 
              isAmountValid={isAmountValid}
              minAmount={minAmount}
            />
            
            <Alert className="bg-primary/5 border-primary/20">
              <AlertDescription className="flex justify-between">
                <span>Montant en Vc que vous recevrez:</span>
                <span className="font-bold">{convertedAmount} Vc</span>
              </AlertDescription>
            </Alert>
            
            {method.id === 'bank-transfer' && <BankTransferFields form={form} />}
            {method.id === 'paypal' && <PayPalFields form={form} />}
            {method.id === 'credit-card' && <CreditCardFields form={form} />}
            
            {(method.id === 'mtn-benin' || method.id === 'moov-africa' || 
              method.id === 'fedapay' || method.id === 'kikiapay') && (
              <MobileMoneyFields form={form} />
            )}
            
            <SubmitButton isAmountValid={isAmountValid} isSubmitting={isSubmitting} />
          </form>
        </Form>
      </div>
      
      <InfoSection method={method} />
    </div>
  );
};

export default CashoutFormManager;
